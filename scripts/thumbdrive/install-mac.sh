#!/usr/bin/env bash
# Install Moli Beans from the thumb drive onto this Mac.
# First run needs internet to download the local models.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="$HERE/app"
INSTALL_ROOT="${HOME}/Library/MoliBeans"
APP_DIR="$INSTALL_ROOT/app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This installer is for a Mac." >&2
  exit 1
fi
if [[ ! -f "$SOURCE_APP/requirements.txt" ]]; then
  echo "Keep this installer next to the app folder on the thumb drive." >&2
  exit 1
fi

echo "Installing Moli Beans on this Mac."
echo "The first install needs internet and can take a while."

echo
echo "== Copying the app"
mkdir -p "$INSTALL_ROOT"
if [[ -d "$APP_DIR" ]]; then
  # Keep an existing index, virtualenv, and .env on a reinstall.
  rsync -a --exclude '.env' --exclude '.venv' --exclude 'chroma_db_local' --exclude 'data_local' \
    "$SOURCE_APP/" "$APP_DIR/"
else
  cp -R "$SOURCE_APP" "$APP_DIR"
fi
cp "$HERE/mac/start-mac.sh" "$INSTALL_ROOT/start-mac.sh"
cp "$HERE/mac/stop-mac.sh" "$INSTALL_ROOT/stop-mac.sh"
chmod +x "$INSTALL_ROOT/start-mac.sh" "$INSTALL_ROOT/stop-mac.sh"

echo
echo "== Checking Python"
if ! command -v python3 >/dev/null 2>&1; then
  echo "Python 3 is not installed." >&2
  echo "Install it from https://www.python.org/downloads/ and run this installer again." >&2
  exit 1
fi
PY_OK="$(python3 -c 'import sys; print(int(sys.version_info >= (3, 10)))')"
if [[ "$PY_OK" != "1" ]]; then
  echo "Python 3.10 or newer is required. This Mac has $(python3 --version)." >&2
  exit 1
fi

echo
echo "== Checking Ollama"
OLLAMA=""
if command -v ollama >/dev/null 2>&1; then
  OLLAMA="$(command -v ollama)"
elif [[ -x /Applications/Ollama.app/Contents/Resources/ollama ]]; then
  OLLAMA="/Applications/Ollama.app/Contents/Resources/ollama"
else
  echo "Ollama is not installed. Downloading it..."
  TMP="$(mktemp -d)"
  curl -fL "https://ollama.com/download/Ollama-darwin.zip" -o "$TMP/Ollama-darwin.zip"
  ditto -x -k "$TMP/Ollama-darwin.zip" /Applications
  OLLAMA="/Applications/Ollama.app/Contents/Resources/ollama"
  if [[ ! -x "$OLLAMA" ]]; then
    echo "Ollama did not install. Install it from https://ollama.com/download and run this again." >&2
    exit 1
  fi
fi

echo
echo "== Installing Python packages"
if [[ ! -x "$APP_DIR/.venv/bin/python" ]]; then
  python3 -m venv "$APP_DIR/.venv"
fi
"$APP_DIR/.venv/bin/python" -m pip install --upgrade pip
"$APP_DIR/.venv/bin/python" -m pip install -r "$APP_DIR/requirements.txt"

echo
echo "== Choosing a model for this Mac"
MEM_GB="$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))"
if (( MEM_GB >= 16 )); then
  CHAT="qwen3:8b"
  VISION="llava:7b"
else
  CHAT="llama3.2:3b"
  VISION="llava:7b"
fi
echo "Memory: about ${MEM_GB} GB. Chat model: ${CHAT}"

if [[ ! -f "$APP_DIR/.env" ]]; then
  cp "$APP_DIR/.env.local.example" "$APP_DIR/.env"
  SECRET="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
  # macOS sed needs the empty -i argument.
  sed -i '' "s/^OPENAI_MODEL=.*/OPENAI_MODEL=$CHAT/" "$APP_DIR/.env"
  sed -i '' "s/^OPENAI_VISION_MODEL=.*/OPENAI_VISION_MODEL=$VISION/" "$APP_DIR/.env"
  sed -i '' "s/^AUTH_SECRET=.*/AUTH_SECRET=$SECRET/" "$APP_DIR/.env"
fi

echo
echo "== Downloading models (this is the slow part)"
if ! curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  nohup "$OLLAMA" serve >/tmp/moli-beans-ollama.log 2>&1 &
  sleep 3
fi
"$OLLAMA" pull "$CHAT"
"$OLLAMA" pull "$VISION"
"$OLLAMA" pull "nomic-embed-text"

echo
echo "== Creating the Desktop icon"
DESKTOP="${HOME}/Desktop/Moli Beans.command"
cat > "$DESKTOP" <<EOF
#!/bin/bash
exec "\$HOME/Library/MoliBeans/start-mac.sh"
EOF
chmod +x "$DESKTOP"

echo
echo "Install finished. Double-click Moli Beans on the Desktop."
echo "The first open can take up to a minute while the model loads."
