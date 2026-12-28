#!/usr/bin/env bash
# Start the installed Mac copy and open it in the browser.
set -euo pipefail

APP_DIR="${HOME}/Library/MoliBeans/app"
URL="http://127.0.0.1:8000"
LOG="${HOME}/Library/MoliBeans/moli-beans.log"

healthy() {
  curl -fsS --max-time 1 "$URL/health" >/dev/null 2>&1
}

if [[ ! -x "$APP_DIR/.venv/bin/uvicorn" ]]; then
  osascript -e 'display alert "Moli Beans is not installed" message "Run Install on Mac.command from the thumb drive first."'
  exit 1
fi

if ! healthy; then
  if ! curl -fsS --max-time 1 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
    if command -v ollama >/dev/null 2>&1; then
      nohup ollama serve >>"$LOG" 2>&1 &
    elif [[ -x /Applications/Ollama.app/Contents/Resources/ollama ]]; then
      nohup /Applications/Ollama.app/Contents/Resources/ollama serve >>"$LOG" 2>&1 &
    elif [[ -x "$HOME/Applications/Ollama.app/Contents/Resources/ollama" ]]; then
      nohup "$HOME/Applications/Ollama.app/Contents/Resources/ollama" serve >>"$LOG" 2>&1 &
    fi
  fi
  cd "$APP_DIR"
  export ANONYMIZED_TELEMETRY=FALSE
  export HF_HUB_OFFLINE=1
  nohup .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000 >>"$LOG" 2>&1 &
  for _ in $(seq 1 60); do
    healthy && break
    sleep 1
  done
fi

if ! healthy; then
  osascript -e 'display alert "Moli Beans did not open" message "It did not start within one minute. See Library/MoliBeans/moli-beans.log in your home folder."'
  exit 1
fi

open "$URL"
