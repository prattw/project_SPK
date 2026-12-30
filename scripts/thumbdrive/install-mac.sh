#!/usr/bin/env bash
# Install Moli Beans from the thumb drive onto this Mac.
# Prints PROGRESS lines for the grey installer window.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="$HERE/app"
OFFLINE="$HERE/offline"
INSTALL_ROOT="${HOME}/Library/MoliBeans"
APP_DIR="$INSTALL_ROOT/app"

progress() {
  echo "PROGRESS $1 $2 $3"
}

fail() {
  echo "ERROR $1"
  exit 1
}

trap 'fail "The install stopped before it finished."' ERR

if [[ "$(uname -s)" != "Darwin" ]]; then
  fail "This installer is for a Mac."
fi
if [[ ! -f "$SOURCE_APP/requirements.txt" ]]; then
  fail "Keep this installer next to the app folder on the thumb drive."
fi
if [[ ! -f "$SOURCE_APP/chroma_db_local/chroma.sqlite3" ]]; then
  fail "This thumb drive is missing the document search index. Rebuild the folder on the laptop that has the library."
fi

progress 0 8 "Copying the app and the document library..."
mkdir -p "$INSTALL_ROOT"
if [[ -d "$APP_DIR" ]]; then
  rsync -a --exclude '.env' --exclude '.venv' --exclude 'chroma_db_local' --exclude 'data_local' \
    "$SOURCE_APP/" "$APP_DIR/"
  if [[ ! -f "$APP_DIR/chroma_db_local/chroma.sqlite3" ]]; then
    rsync -a "$SOURCE_APP/chroma_db_local/" "$APP_DIR/chroma_db_local/"
    rsync -a "$SOURCE_APP/data_local/" "$APP_DIR/data_local/"
  fi
else
  cp -R "$SOURCE_APP" "$APP_DIR"
fi
cp "$HERE/mac/start-mac.sh" "$INSTALL_ROOT/start-mac.sh"
cp "$HERE/mac/stop-mac.sh" "$INSTALL_ROOT/stop-mac.sh"
chmod +x "$INSTALL_ROOT/start-mac.sh" "$INSTALL_ROOT/stop-mac.sh"

progress 1 30 "Setting up Python and Ollama..."
ARCH="$(uname -m)"
if [[ "$ARCH" != "arm64" ]]; then
  fail "This thumb drive supports Apple Silicon Macs (M1 or newer). This Mac reports processor $ARCH."
fi
PY_ARCHIVE="$OFFLINE/python/mac-arm64.tar.gz"
WHEEL_DIR="$OFFLINE/wheels/mac-arm64"
LOCK="$OFFLINE/wheels/mac-arm64.lock"
PYTHON="$INSTALL_ROOT/python/bin/python3"
if [[ ! -x "$PYTHON" ]]; then
  [[ -f "$PY_ARCHIVE" ]] || fail "The bundled Python is missing from the thumb drive."
  rm -rf "$INSTALL_ROOT/python-unpack"
  mkdir -p "$INSTALL_ROOT/python-unpack"
  tar -xzf "$PY_ARCHIVE" -C "$INSTALL_ROOT/python-unpack"
  rm -rf "$INSTALL_ROOT/python"
  mv "$INSTALL_ROOT/python-unpack/python" "$INSTALL_ROOT/python"
  rm -rf "$INSTALL_ROOT/python-unpack"
fi
[[ -x "$PYTHON" ]] || fail "The bundled Python did not unpack."

OLLAMA=""
if command -v ollama >/dev/null 2>&1; then
  OLLAMA="$(command -v ollama)"
elif [[ -x /Applications/Ollama.app/Contents/Resources/ollama ]]; then
  OLLAMA="/Applications/Ollama.app/Contents/Resources/ollama"
elif [[ -x "$HOME/Applications/Ollama.app/Contents/Resources/ollama" ]]; then
  OLLAMA="$HOME/Applications/Ollama.app/Contents/Resources/ollama"
else
  mkdir -p "$HOME/Applications"
  ditto -x -k "$OFFLINE/ollama/Ollama-darwin.zip" "$HOME/Applications" || fail "The bundled Ollama app did not unpack."
  OLLAMA="$HOME/Applications/Ollama.app/Contents/Resources/ollama"
  [[ -x "$OLLAMA" ]] || fail "The bundled Ollama app did not unpack."
fi

progress 2 55 "Copying the models. This can take a while..."
mkdir -p "$HOME/.ollama/models"
rsync -a "$OFFLINE/models/" "$HOME/.ollama/models/"
for model in qwen3:8b llama3.2:3b llava:7b nomic-embed-text; do
  name="${model%%:*}"
  tag="${model##*:}"
  if [[ "$name" == "$tag" ]]; then tag="latest"; fi
  if [[ ! -f "$HOME/.ollama/models/manifests/registry.ollama.ai/library/$name/$tag" ]]; then
    fail "The model $model was not copied. Rebuild the thumb drive."
  fi
done

progress 2 75 "Installing the Python packages from the thumb drive..."
if [[ ! -x "$APP_DIR/.venv/bin/python" ]]; then
  "$PYTHON" -m venv "$APP_DIR/.venv" || fail "Could not create the Python environment."
fi
"$APP_DIR/.venv/bin/python" -m pip install --no-index --find-links "$WHEEL_DIR" -r "$LOCK" \
  || fail "Could not install the Python packages from the thumb drive."

progress 3 90 "Creating the Desktop icon..."
MEM_GB="$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))"
if (( MEM_GB >= 16 )); then CHAT="qwen3:8b"; else CHAT="llama3.2:3b"; fi
if [[ ! -f "$APP_DIR/.env" ]]; then
  SECRET="$("$PYTHON" -c 'import secrets; print(secrets.token_hex(24))')"
  cat > "$APP_DIR/.env" <<EOF
OPENAI_BASE_URL=http://127.0.0.1:11434/v1
OPENAI_API_KEY=ollama
OPENAI_MODEL=$CHAT
OPENAI_VISION_MODEL=llava:7b
OPENAI_VISION_API_KEY=
OPENAI_EMBEDDING_MODEL=nomic-embed-text
EMBEDDING_PROVIDER=openai
OFFLINE_ONLY=true
ENABLE_AGENT_MODE=true
ACCESS_ROSTER=
AUTH_SECRET=$SECRET
HOST=127.0.0.1
PORT=8000
CHROMA_PERSIST_DIR=./chroma_db_local
DATA_DIR=./data_local
APP_DISPLAY_NAME=Moli Beans
APP_ICON_PATH=/static/img/moli-beans-icon.png
APP_WELCOME_TITLE=Moli's USACE Policies and Publications AI Agent
MAX_CONTEXT_CHARS=40000
MAX_UPLOAD_MB=780
ANONYMIZED_TELEMETRY=FALSE
EOF
fi

DESKTOP="${HOME}/Desktop/Moli Beans.command"
cat > "$DESKTOP" <<EOF
#!/bin/bash
exec "\$HOME/Library/MoliBeans/start-mac.sh"
EOF
chmod +x "$DESKTOP"

progress 3 100 "Install finished."
