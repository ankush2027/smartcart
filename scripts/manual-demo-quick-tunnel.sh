#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
PYTHON="${PYTHON:-/Users/Ankush/Desktop/smart-cart/.venv/bin/python}"
CLOUDFLARED="${CLOUDFLARED:-$(command -v cloudflared || true)}"
SMARTCART_FIREBASE_URL="${SMARTCART_FIREBASE_URL:-https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app}"
GOOGLE_APPLICATION_CREDENTIALS="${GOOGLE_APPLICATION_CREDENTIALS:-/Users/Ankush/Desktop/smart-cart/smartcart-16807-firebase-adminsdk-fbsvc-1ecfb44975.json}"
SMARTCART_DATABASE_PATH="${SMARTCART_DATABASE_PATH:-$ROOT/data/smartcart_demo.db}"
SMARTCART_API_HOST=127.0.0.1
SMARTCART_API_PORT=5050
ORIGIN="http://${SMARTCART_API_HOST}:${SMARTCART_API_PORT}"
BACKEND_PID=""
TUNNEL_PID=""
STATE_DIR=""

fail() { printf 'SmartCart manual tunnel blocked: %s\n' "$1" >&2; exit 1; }
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  if [[ -n "$TUNNEL_PID" ]]; then kill "$TUNNEL_PID" 2>/dev/null || true; wait "$TUNNEL_PID" 2>/dev/null || true; fi
  if [[ -n "$BACKEND_PID" ]]; then kill "$BACKEND_PID" 2>/dev/null || true; wait "$BACKEND_PID" 2>/dev/null || true; fi
  if [[ -n "$STATE_DIR" && -d "$STATE_DIR" && ! -L "$STATE_DIR" ]]; then rm -rf -- "$STATE_DIR"; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cd "$ROOT"
[[ -x "$PYTHON" ]] || fail 'configured Python environment is unavailable'
[[ -n "$CLOUDFLARED" && -x "$CLOUDFLARED" ]] || fail 'cloudflared is not installed or is not on PATH'
[[ -f "$GOOGLE_APPLICATION_CREDENTIALS" ]] || fail 'Firebase service-account file is missing; set GOOGLE_APPLICATION_CREDENTIALS to its external path'
[[ -f "$SMARTCART_DATABASE_PATH" ]] || fail 'isolated demo database is missing; refusing to create an empty database'
[[ -f data/model_info/best.pt ]] || fail 'YOLO model is missing at data/model_info/best.pt'
[[ -f app/android/app/google-services.json ]] || fail 'Android google-services.json is missing'
command -v lsof >/dev/null 2>&1 || fail 'lsof is required for safe port preflight'
if lsof -nP -iTCP:"$SMARTCART_API_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  fail "port $SMARTCART_API_PORT already has a listener; stop only a known SmartCart process, then retry"
fi
"$PYTHON" -B - "$SMARTCART_API_PORT" <<'PY' || fail 'backend port cannot be bound locally'
import socket, sys
sock = socket.socket()
try:
    sock.bind(('127.0.0.1', int(sys.argv[1])))
finally:
    sock.close()
PY

export SMARTCART_FIREBASE_URL GOOGLE_APPLICATION_CREDENTIALS SMARTCART_DATABASE_PATH
export SMARTCART_API_HOST SMARTCART_API_PORT PYTHONDONTWRITEBYTECODE=1
STATE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/smartcart-manual-tunnel.XXXXXX")"
chmod 700 "$STATE_DIR"

printf 'Starting manual-demo backend on 127.0.0.1:%s...\n' "$SMARTCART_API_PORT"
"$PYTHON" -B -m edge.api.run_server >"$STATE_DIR/backend.log" 2>&1 &
BACKEND_PID=$!

"$PYTHON" -B - "$ORIGIN/pair-cart" <<'PY' || fail 'backend did not become reachable on its local pairing route'
import sys, time
from urllib.request import Request, urlopen
from urllib.error import HTTPError, URLError
url = sys.argv[1]
deadline = time.monotonic() + 45
while time.monotonic() < deadline:
    try:
        urlopen(Request(url, method='GET'), timeout=2)
    except HTTPError as exc:
        if exc.code == 405 and 'POST' in (exc.headers.get('Allow') or ''):
            print('Backend ready: GET /pair-cart returns expected 405; route allows POST.')
            raise SystemExit(0)
    except (URLError, TimeoutError, OSError):
        pass
    time.sleep(1)
raise SystemExit(1)
PY

printf 'Starting Cloudflare Quick Tunnel to %s...\n' "$ORIGIN"
"$CLOUDFLARED" tunnel --protocol http2 --url "$ORIGIN" >"$STATE_DIR/cloudflared.log" 2>&1 &
TUNNEL_PID=$!
TUNNEL_URL=""
for _ in $(seq 1 120); do
  kill -0 "$TUNNEL_PID" 2>/dev/null || fail 'cloudflared exited before publishing a Quick Tunnel URL'
  TUNNEL_URL="$(grep -Eo 'https://[[:alnum:]-]+\.trycloudflare\.com' "$STATE_DIR/cloudflared.log" | tail -n 1 || true)"
  [[ -z "$TUNNEL_URL" ]] || break
  sleep 1
done
[[ -n "$TUNNEL_URL" ]] || fail 'cloudflared did not publish a trycloudflare.com URL within 120 seconds'

"$PYTHON" -B - "$TUNNEL_URL/pair-cart" <<'PY' || fail 'public HTTPS tunnel did not reach the manual backend pairing route'
import ssl, sys, time
from urllib.request import Request, urlopen
from urllib.error import HTTPError, URLError
try:
    import certifi
    context = ssl.create_default_context(cafile=certifi.where())
except ImportError:
    context = ssl.create_default_context()
url = sys.argv[1]
deadline = time.monotonic() + 120
while time.monotonic() < deadline:
    try:
        urlopen(Request(url, method='GET'), timeout=10, context=context)
    except HTTPError as exc:
        if exc.code == 405 and 'POST' in (exc.headers.get('Allow') or ''):
            print('Public HTTPS check passed: /pair-cart reached the backend; GET is correctly rejected and POST is allowed.')
            raise SystemExit(0)
    except (URLError, TimeoutError, OSError):
        pass
    time.sleep(2)
raise SystemExit(1)
PY

printf '\nCloudflare Quick Tunnel is ready. Keep this Terminal open; Ctrl-C stops the tunnel and backend.\n'
printf 'Public HTTPS URL: %s\n' "$TUNNEL_URL"
printf 'Flutter API base URL: %s\n' "$TUNNEL_URL"
while kill -0 "$TUNNEL_PID" 2>/dev/null; do sleep 1; done
fail 'cloudflared stopped unexpectedly'
