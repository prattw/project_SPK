#!/usr/bin/env bash
# Stops the Mac copy of Moli Beans. Does not uninstall it.
pkill -f 'uvicorn app.main:app' >/dev/null 2>&1 || true
echo "Moli Beans stopped."
