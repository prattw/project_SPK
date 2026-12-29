#!/bin/bash
# Double-click this on a Mac. A grey window shows the install.
cd "$(dirname "$0")"
INSTALL_ROOT="${HOME}/Library/MoliBeans"
PYTHON="$INSTALL_ROOT/python/bin/python3"
ARCHIVE="$(pwd)/offline/python/mac-arm64.tar.gz"

notify() {
  /usr/bin/osascript -e "display alert \"Moli Beans install did not finish\" message \"$1\""
}

if [[ "$(uname -m)" != "arm64" ]]; then
  notify "This thumb drive supports Apple Silicon Macs (M1 or newer)."
  exit 1
fi
if [[ ! -f "$ARCHIVE" ]]; then
  notify "The bundled Python is missing from the thumb drive."
  exit 1
fi
if [[ ! -x "$PYTHON" ]]; then
  mkdir -p "$INSTALL_ROOT/python-unpack"
  if ! tar -xzf "$ARCHIVE" -C "$INSTALL_ROOT/python-unpack"; then
    notify "Could not unpack the bundled Python."
    exit 1
  fi
  rm -rf "$INSTALL_ROOT/python"
  mv "$INSTALL_ROOT/python-unpack/python" "$INSTALL_ROOT/python"
  rm -rf "$INSTALL_ROOT/python-unpack"
fi
if [[ ! -x "$PYTHON" ]]; then
  notify "The bundled Python did not unpack."
  exit 1
fi
exec "$PYTHON" "./mac/install_gui.py"
