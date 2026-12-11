#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ASSET_DIR="${INSBIRDING_ASSETS:-$PROJECT_DIR}"
PYTHON_BIN="$ASSET_DIR/work/bioclip-venv/bin/python"
export PATH="/opt/homebrew/bin:$PATH"
export PYTORCH_ENABLE_MPS_FALLBACK=1
if [ ! -f "$PROJECT_DIR/server/.token" ]; then
  "$PYTHON_BIN" -c 'import secrets,sys,pathlib; p=pathlib.Path(sys.argv[1]); p.write_text(secrets.token_urlsafe(18)); p.chmod(0o600)' "$PROJECT_DIR/server/.token"
fi
printf 'Mac service: http://%s:8765\n' "$(ipconfig getifaddr en0 || true)"
printf 'Access token: '
cat "$PROJECT_DIR/server/.token"
printf '\nKeep this window open while testing.\n'
exec "$PYTHON_BIN" "$PROJECT_DIR/server/service.py" --assets "$ASSET_DIR" --host 0.0.0.0 --token-file "$PROJECT_DIR/server/.token"
