#!/usr/bin/env bash
# Build a folder you can copy onto an exFAT thumb drive.
#
#   ./scripts/thumbdrive/package.sh
#   ./scripts/thumbdrive/package.sh /path/to/output
#
# The folder does not include your documents, your search index, or .env.
# Each laptop installs its own empty copy.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${1:-$ROOT/dist/MoliBeans}"

rm -rf "$OUT"
mkdir -p "$OUT/app" "$OUT/windows" "$OUT/mac"

# Application source only. No secrets, no index, no virtualenv.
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

cp "$ROOT/scripts/thumbdrive/README.txt" "$OUT/README.txt"
cp "$ROOT/scripts/thumbdrive/Install-Windows.bat" "$OUT/Install on Windows.bat"
cp "$ROOT/scripts/thumbdrive/Install-Windows.ps1" "$OUT/windows/Install-Windows.ps1"
cp "$ROOT/scripts/thumbdrive/Start-Windows.ps1" "$OUT/windows/Start-Windows.ps1"
cp "$ROOT/scripts/thumbdrive/Stop-Windows.ps1" "$OUT/windows/Stop-Windows.ps1"
cp "$ROOT/scripts/windows/app-icon.ico" "$OUT/windows/app-icon.ico"
cp "$ROOT/scripts/thumbdrive/Install-Mac.command" "$OUT/Install on Mac.command"
cp "$ROOT/scripts/thumbdrive/install-mac.sh" "$OUT/mac/install-mac.sh"
cp "$ROOT/scripts/thumbdrive/start-mac.sh" "$OUT/mac/start-mac.sh"
cp "$ROOT/scripts/thumbdrive/stop-mac.sh" "$OUT/mac/stop-mac.sh"

chmod +x "$OUT/Install on Mac.command" "$OUT/mac/"*.sh

echo "Thumb-drive folder ready:"
echo "  $OUT"
echo "Copy that whole MoliBeans folder onto an exFAT thumb drive."
echo "It does not contain your documents or your search index."
