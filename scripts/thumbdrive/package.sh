#!/usr/bin/env bash
# Build a folder you can copy onto an exFAT thumb drive.
#
#   ./scripts/thumbdrive/package.sh
#   ./scripts/thumbdrive/package.sh /path/to/output
#
# Run this on the laptop that already has the document library. The build
# machine needs internet once, to download Python, Ollama, and the Python
# packages. The finished folder installs on a field laptop with no internet
# and no API key.
#
# Optional:
#   MOLI_LIBRARY="/path/to/Master Library:/path/to/Textbooks"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${1:-$ROOT/dist/MoliBeans}"
CACHE="$ROOT/dist/offline-cache"
PY_RELEASE="20261215"
PY_VERSION="3.12.16"
MODELS=(qwen3:8b llama3.2:3b llava:7b nomic-embed-text)

die() { echo "$*" >&2; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "This build needs $1."
}

echo "Building an offline Moli Beans thumb-drive folder."
echo "Stop the app first so the search index is copied cleanly."

for pid in $(pgrep -f '[u]vicorn app.main' || true); do
  cwd="$(readlink "/proc/$pid/cwd" 2>/dev/null || true)"
  if [[ "$cwd" == "$ROOT" ]]; then
    die "Moli Beans is running from $ROOT. Stop it, then run this again."
  fi
done

INDEX="$ROOT/chroma_db_local"
[[ -f "$INDEX/chroma.sqlite3" ]] || die "No search index at $INDEX. Build this package on the laptop that already ingested the library."

need_cmd curl
need_cmd tar
need_cmd python3

mkdir -p "$CACHE"

download() {
  local url="$1" dest="$2"
  if [[ -f "$dest" ]]; then
    echo "Already downloaded: $(basename "$dest")"
    return
  fi
  echo "Downloading $(basename "$dest")"
  curl -fL --retry 3 --retry-delay 2 -o "$dest.partial" "$url"
  mv "$dest.partial" "$dest"
}

# --- document folders -------------------------------------------------------
library_dirs=()
if [[ -n "${MOLI_LIBRARY:-}" ]]; then
  IFS=':' read -r -a library_dirs <<< "$MOLI_LIBRARY"
else
  shopt -s nullglob
  for candidate in \
    /mnt/c/Users/*/Documents/"Master Library" \
    /mnt/c/Users/*/Documents/Textbooks \
    "$HOME/Documents/Master Library" \
    "$HOME/Documents/Textbooks"
  do
    [[ -d "$candidate" ]] && library_dirs+=("$candidate")
  done
  shopt -u nullglob
fi

doc_count=0
if [[ -d "$ROOT/data_local" ]]; then
  doc_count="$(find "$ROOT/data_local" -type f ! -name '.*' ! -name '*.db' ! -path '*/_*' | wc -l)"
fi
for dir in "${library_dirs[@]}"; do
  [[ -d "$dir" ]] || die "Library folder not found: $dir"
  doc_count=$((doc_count + $(find "$dir" -type f ! -name '.*' | wc -l)))
done
if (( doc_count == 0 )); then
  die "No library documents found. Set MOLI_LIBRARY to the Master Library folder and run this again."
fi

# --- models -----------------------------------------------------------------
OLLAMA_MODELS="${OLLAMA_MODELS:-$HOME/.ollama/models}"
if ! curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  need_cmd ollama
  echo "Starting Ollama so missing models can be downloaded on this build machine."
  ollama serve >/tmp/moli-package-ollama.log 2>&1 &
  sleep 3
fi
need_cmd ollama
for model in "${MODELS[@]}"; do
  if ! ollama show "$model" >/dev/null 2>&1; then
    echo "Downloading model $model onto this build machine."
    ollama pull "$model"
  fi
done

copy_model() {
  local model="$1" dest="$2"
  python3 - "$OLLAMA_MODELS" "$model" "$dest" <<'PY'
import json, shutil, sys
from pathlib import Path

root = Path(sys.argv[1])
model = sys.argv[2]
dest = Path(sys.argv[3])
name, _, tag = model.partition(":")
tag = tag or "latest"
manifest = root / "manifests" / "registry.ollama.ai" / "library" / name / tag
if not manifest.is_file():
    raise SystemExit(f"Model manifest missing for {model}: {manifest}")
target_manifest = dest / manifest.relative_to(root)
target_manifest.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(manifest, target_manifest)
data = json.loads(manifest.read_text())
digests = [data.get("config", {}).get("digest", "")]
digests.extend(layer.get("digest", "") for layer in data.get("layers", []))
for digest in digests:
    if not digest:
        continue
    blob = root / "blobs" / digest.replace(":", "-")
    if not blob.is_file():
        raise SystemExit(f"Model file missing for {model}: {blob}")
    target = dest / "blobs" / blob.name
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists():
        shutil.copy2(blob, target)
print(f"Copied model {model}")
PY
}

# --- offline runtimes, downloaded once on this build machine ----------------
PY_BASE="https://github.com/astral-sh/python-build-standalone/releases/download/${PY_RELEASE}"
download "$PY_BASE/cpython-${PY_VERSION}%2B${PY_RELEASE}-x86_64-pc-windows-msvc-install_only.tar.gz" \
  "$CACHE/python-windows-amd64.tar.gz"
download "$PY_BASE/cpython-${PY_VERSION}%2B${PY_RELEASE}-aarch64-apple-darwin-install_only.tar.gz" \
  "$CACHE/python-mac-arm64.tar.gz"
download "https://ollama.com/download/OllamaSetup.exe" "$CACHE/OllamaSetup.exe"
download "https://ollama.com/download/Ollama-darwin.zip" "$CACHE/Ollama-darwin.zip"

if [[ ! -x "$CACHE/uv" ]]; then
  echo "Downloading the wheel resolver."
  curl -fL --retry 3 -o "$CACHE/uv.tar.gz" \
    "https://github.com/astral-sh/uv/releases/latest/download/uv-x86_64-unknown-linux-gnu.tar.gz"
  tar -tzf "$CACHE/uv.tar.gz" | head
  tar -xzf "$CACHE/uv.tar.gz" -C "$CACHE"
  # The archive contains a folder with the uv binary.
  found="$(find "$CACHE" -type f -name uv | head -n 1)"
  [[ -n "$found" ]] || die "Could not unpack uv."
  cp "$found" "$CACHE/uv"
  chmod +x "$CACHE/uv"
fi

fetch_wheels() {
  local platform="$1" pip_platform="$2" dest="$3" lock="$4"
  if [[ -f "$lock" && "$lock" -nt "$ROOT/scripts/thumbdrive/requirements-offline.txt" && -d "$dest" && -n "$(find "$dest" -name '*.whl' -print -quit)" ]]; then
    echo "Already downloaded wheels for $platform"
    return
  fi
  echo "Downloading Python packages for $platform"
  rm -rf "$dest"
  mkdir -p "$dest"
  "$CACHE/uv" pip compile "$ROOT/scripts/thumbdrive/requirements-offline.txt" \
    --python-version 3.12 --python-platform "$platform" -o "$lock"
  PIP=(python3 -m pip)
  if [[ -x "$ROOT/.venv/bin/pip" ]]; then
    PIP=("$ROOT/.venv/bin/pip")
  fi
  "${PIP[@]}" download -r "$lock" -d "$dest" \
    --platform "$pip_platform" --python-version 312 --implementation cp \
    --only-binary=:all: --no-deps
}

fetch_wheels x86_64-pc-windows-msvc win_amd64 "$CACHE/wheels-windows" "$CACHE/windows.lock"
# Current Mac wheels for these packages require macOS 13 or newer.
# Intel Macs are omitted: cryptography 43 and later no longer publishes
# Intel Mac builds, and this app requires cryptography 43 or newer.
fetch_wheels aarch64-apple-darwin macosx_13_0_arm64 "$CACHE/wheels-mac-arm64" "$CACHE/mac-arm64.lock"

# --- assemble ---------------------------------------------------------------
rm -rf "$OUT"
mkdir -p "$OUT/app" "$OUT/windows" "$OUT/mac" "$OUT/offline/models" \
  "$OUT/offline/wheels/windows" "$OUT/offline/wheels/mac-arm64" \
  "$OUT/offline/python" "$OUT/offline/ollama"

tar -C "$ROOT" \
  --exclude='.git' \
  --exclude='.venv' \
  --exclude='venv' \
  --exclude='.env' \
  --exclude='chroma_db' \
  --exclude='chroma_db_local' \
  --exclude='data' \
  --exclude='data_local' \
  --exclude='dist' \
  --exclude='__pycache__' \
  --exclude='*.pyc' \
  --exclude='auth.db' \
  --exclude='*.log' \
  -cf - \
  app static scripts requirements.txt start.sh .env.local.example \
  | tar -C "$OUT/app" -xf -

echo "Copying the search index"
mkdir -p "$OUT/app/chroma_db_local"
tar -C "$INDEX" -cf - . | tar -C "$OUT/app/chroma_db_local" -xf -

echo "Copying library documents"
mkdir -p "$OUT/app/data_local"
if [[ -d "$ROOT/data_local" ]]; then
  tar -C "$ROOT/data_local" \
    --exclude='*.db' --exclude='*.log' --exclude='_agent_output' --exclude='.*' \
    -cf - . | tar -C "$OUT/app/data_local" -xf -
fi
for dir in "${library_dirs[@]}"; do
  name="$(basename "$dir")"
  mkdir -p "$OUT/app/data_local/$name"
  tar -C "$dir" -cf - . | tar -C "$OUT/app/data_local/$name" -xf -
done

echo "Copying local models"
for model in "${MODELS[@]}"; do
  copy_model "$model" "$OUT/offline/models"
done

cp "$CACHE/python-windows-amd64.tar.gz" "$OUT/offline/python/windows-amd64.tar.gz"
cp "$CACHE/python-mac-arm64.tar.gz" "$OUT/offline/python/mac-arm64.tar.gz"
cp "$CACHE/OllamaSetup.exe" "$OUT/offline/ollama/OllamaSetup.exe"
cp "$CACHE/Ollama-darwin.zip" "$OUT/offline/ollama/Ollama-darwin.zip"
cp -a "$CACHE/wheels-windows/." "$OUT/offline/wheels/windows/"
cp -a "$CACHE/wheels-mac-arm64/." "$OUT/offline/wheels/mac-arm64/"
cp "$CACHE/windows.lock" "$OUT/offline/wheels/windows.lock"
cp "$CACHE/mac-arm64.lock" "$OUT/offline/wheels/mac-arm64.lock"

# The field copy must not carry a key or a cloud endpoint.
if find "$OUT" -name '.env' | grep -q .; then
  die "Refusing to ship a .env file."
fi

cp "$ROOT/scripts/thumbdrive/README.txt" "$OUT/README.txt"
cp "$ROOT/scripts/thumbdrive/Install-Windows.bat" "$OUT/Install on Windows.bat"
cp "$ROOT/scripts/thumbdrive/Install-Windows.ps1" "$OUT/windows/Install-Windows.ps1"
cp "$ROOT/scripts/thumbdrive/Start-Windows.ps1" "$OUT/windows/Start-Windows.ps1"
cp "$ROOT/scripts/thumbdrive/Stop-Windows.ps1" "$OUT/windows/Stop-Windows.ps1"
cp "$ROOT/scripts/windows/app-icon.ico" "$OUT/windows/app-icon.ico"
cp "$ROOT/scripts/thumbdrive/Install-Mac.command" "$OUT/Install on Mac.command"
cp "$ROOT/scripts/thumbdrive/install-mac.sh" "$OUT/mac/install-mac.sh"
cp "$ROOT/scripts/thumbdrive/install_gui.py" "$OUT/mac/install_gui.py"
cp "$ROOT/scripts/thumbdrive/start-mac.sh" "$OUT/mac/start-mac.sh"
cp "$ROOT/scripts/thumbdrive/stop-mac.sh" "$OUT/mac/stop-mac.sh"
chmod +x "$OUT/Install on Mac.command" "$OUT/mac/"*.sh "$OUT/mac/install_gui.py"

echo
echo "Thumb-drive folder ready:"
echo "  $OUT"
du -sh "$OUT" "$OUT/app/data_local" "$OUT/app/chroma_db_local" "$OUT/offline/models"
echo "Copy that whole MoliBeans folder onto an exFAT thumb drive."
echo "The drive needs at least that much free space. Field install needs no internet and no API key."
