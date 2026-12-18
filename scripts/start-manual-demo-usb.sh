#!/usr/bin/env bash
# Start the isolated manual camera demo over an attached Android USB connection. Cleanup targets only processes
# this invocation started; an existing listener is never killed.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
PYTHON="${PYTHON:-/Users/Ankush/Desktop/smart-cart/.venv/bin/python}"
FLUTTER="${FLUTTER:-/Users/Ankush/flutter/bin/flutter}"
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
USB_PORT=5052
DEVICE_ID="${ANDROID_SERIAL:-}"
ANDROID_SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
AAPT="${AAPT:-}"
EXPECTED_DB="$ROOT/data/smartcart_demo.db"
SMARTCART_DATABASE_PATH="${SMARTCART_DATABASE_PATH:-$EXPECTED_DB}"
SMARTCART_FIREBASE_URL="${SMARTCART_FIREBASE_URL:-https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app}"
GOOGLE_APPLICATION_CREDENTIALS="${GOOGLE_APPLICATION_CREDENTIALS:-/Users/Ankush/Desktop/smart-cart/smartcart-16807-firebase-adminsdk-fbsvc-1ecfb44975.json}"
SMARTCART_CART_ID="${SMARTCART_CART_ID:-CART-001}"
SMARTCART_ALLOWED_CARTS="${SMARTCART_ALLOWED_CARTS:-CART-001,CART-002,CART-003,CART-004,CART-005}"
# Reuse the existing customer-capable demo API port when it is already
# running. The launcher verifies its command, database, Firebase URL, and
# protected routes before reuse; a conflicting listener is never killed.
SMARTCART_API_PORT="${SMARTCART_API_PORT:-5051}"
ORIGIN="http://127.0.0.1:$SMARTCART_API_PORT"
TUNNEL_URL=""
BACKEND_PID=""
TUNNEL_PID=""
BACKEND_OWNED=0
STATE_DIR=""
APK="$ROOT/app/build/app/outputs/flutter-apk/app-debug.apk"

fail() { printf 'SmartCart demo could not start: %s\n' "$1" >&2; exit 1; }
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  if [[ -n "$TUNNEL_PID" ]]; then
    "$ADB" -s "$DEVICE_ID" reverse --remove tcp:5052 >/dev/null 2>&1 || true
    kill "$TUNNEL_PID" 2>/dev/null || true
    wait "$TUNNEL_PID" 2>/dev/null || true
  fi
  if [[ "$BACKEND_OWNED" == 1 && -n "$BACKEND_PID" ]]; then
    kill "$BACKEND_PID" 2>/dev/null || true
    wait "$BACKEND_PID" 2>/dev/null || true
  fi
  if [[ -n "$STATE_DIR" && -d "$STATE_DIR" && ! -L "$STATE_DIR" ]]; then
    case "$STATE_DIR" in "${TMPDIR:-/tmp}"/smartcart-manual-demo.*) rm -rf -- "$STATE_DIR" ;; esac
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cd "$ROOT"
[[ -x "$PYTHON" ]] || fail 'the configured SmartCart Python environment is unavailable'
[[ -x "$FLUTTER" ]] || fail 'the configured Flutter executable is unavailable'
[[ -x "$ADB" ]] || fail 'Android adb is unavailable'
if [[ -z "$DEVICE_ID" ]]; then
  devices=($("$ADB" devices | awk 'NR>1 && $2=="device" {print $1}'))
  (( ${#devices[@]} == 1 )) || fail 'connect exactly one Android phone and allow USB debugging, or set ANDROID_SERIAL'
  DEVICE_ID="${devices[0]}"
fi
[[ "$("$ADB" -s "$DEVICE_ID" get-state)" == device ]] || fail 'phone is not connected and authorized'
[[ -z "$(lsof -nP -t -iTCP:"$USB_PORT" -sTCP:LISTEN 2>/dev/null || true)" ]] || fail 'USB adapter port 5052 is occupied; stop the previous USB demo terminal first'
[[ -f "$GOOGLE_APPLICATION_CREDENTIALS" && -r "$GOOGLE_APPLICATION_CREDENTIALS" ]] || fail 'the external Firebase service-account file is unavailable or unreadable'
[[ "$SMARTCART_DATABASE_PATH" == "$EXPECTED_DB" ]] || fail "SMARTCART_DATABASE_PATH must be the isolated demo database: $EXPECTED_DB"
[[ "$SMARTCART_FIREBASE_URL" == 'https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app' ]] || fail 'the configured Firebase RTDB URL does not match this app build'
[[ -f "$EXPECTED_DB" ]] || fail 'the existing isolated demo database is missing; refusing to create an empty database'
[[ -f "$ROOT/data/model_info/best.pt" ]] || fail 'the existing YOLO model is missing'
[[ -f "$ROOT/configs/prototype_catalog.json" ]] || fail 'the existing prototype catalogue is missing'
[[ -f "$ROOT/app/android/app/google-services.json" ]] || fail 'Android google-services.json is missing'
[[ -f "$ROOT/app/pubspec.lock" ]] || fail 'Flutter dependency lockfile is missing'
[[ "$SMARTCART_API_PORT" =~ ^[0-9]+$ ]] && (( SMARTCART_API_PORT >= 1 && SMARTCART_API_PORT <= 65535 )) || fail 'SMARTCART_API_PORT must be a valid TCP port'
[[ -n "$SMARTCART_CART_ID" && ",$SMARTCART_ALLOWED_CARTS," == *",$SMARTCART_CART_ID,"* ]] || fail 'SMARTCART_CART_ID must be included in SMARTCART_ALLOWED_CARTS'
command -v lsof >/dev/null 2>&1 || fail 'lsof is required to inspect an occupied backend port'

# Read-only validation: no credentials or private-key content is printed.
"$PYTHON" -B - "$ROOT" "$EXPECTED_DB" "$GOOGLE_APPLICATION_CREDENTIALS" "$SMARTCART_FIREBASE_URL" <<'PY' || fail 'workspace assets, database, Android Firebase config, or external credential validation failed'
import json, pathlib, re, sqlite3, sys
root, db_path, credential_path = map(pathlib.Path, sys.argv[1:4])
firebase_url = sys.argv[4]
try:
    credential_path = credential_path.resolve(strict=True)
    if credential_path.is_relative_to(root.resolve()):
        raise ValueError('credential file must remain external to this workspace')
    account = json.loads(credential_path.read_text())
    if (account.get('type') != 'service_account' or
        account.get('project_id') != 'smartcart-16807' or
        not account.get('client_email') or not account.get('private_key')):
        raise ValueError('service account is incomplete or for another Firebase project')
    if firebase_url != 'https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app':
        raise ValueError('Firebase RTDB URL does not match the isolated app')
    services = json.loads((root / 'app/android/app/google-services.json').read_text())
    if services.get('project_info', {}).get('project_id') != 'smartcart-16807':
        raise ValueError('google-services.json project mismatch')
    packages = {client.get('client_info', {}).get('android_client_info', {}).get('package_name')
                for client in services.get('client', [])}
    if 'com.smartcart.app' not in packages:
        raise ValueError('google-services.json package mismatch')
    options = (root / 'app/lib/firebase_options.dart').read_text()
    if not re.search(r"projectId:\s*'smartcart-16807'", options):
        raise ValueError('Flutter Firebase options project mismatch')
    if not re.search(r"databaseURL:\s*'" + re.escape(firebase_url) + r"'", options):
        raise ValueError('Flutter Firebase RTDB URL mismatch')
    connection = sqlite3.connect(f'file:{db_path}?mode=ro', uri=True)
    try:
        if connection.execute('PRAGMA integrity_check').fetchone()[0] != 'ok':
            raise ValueError('SQLite integrity check failed')
        tables = {row[0] for row in connection.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if not {'products', 'sessions', 'bill_items', 'customers'} <= tables:
            raise ValueError('existing SQLite database is missing required tables')
        columns = {row[1] for row in connection.execute('PRAGMA table_info(products)')}
        if not {'yolo_class', 'is_active'} <= columns:
            raise ValueError('existing product catalogue is missing camera fields')
        active = {row[0] for row in connection.execute('SELECT yolo_class FROM products WHERE is_active=1')}
        expected = {'Lifebuoy', '1 to 3 Noodles Rs 5', '1 to 3 Noodles Rs 10', 'Coca Cola', 'Lays'}
        if not expected <= active:
            raise ValueError('active SQLite catalogue does not contain all five manual-demo classes')
    finally:
        connection.close()
except Exception:
    raise SystemExit(1)
mode = credential_path.stat().st_mode & 0o777
if mode & 0o077:
    print(f'Warning: external service-account file permissions are {mode:o}; group/other access is enabled. Key contents are withheld; this launcher will not change permissions.')
print('Workspace assets, Firebase project/package mapping, external service-account structure, and SQLite catalogue verified (secret values withheld).')
PY

export SMARTCART_FIREBASE_URL GOOGLE_APPLICATION_CREDENTIALS SMARTCART_DATABASE_PATH
export SMARTCART_ALLOWED_CARTS SMARTCART_API_HOST=127.0.0.1
export SMARTCART_API_PORT PORT="$SMARTCART_API_PORT"
export SMARTCART_TRUSTED_PROXY=127.0.0.1
# Local demo admission still requires a Firebase-verified customer token; role,
# ownership, and cart/session invariants remain enforced by the cloud API.
export SMARTCART_ALLOW_ALL_VERIFIED_CUSTOMERS="${SMARTCART_ALLOW_ALL_VERIFIED_CUSTOMERS:-true}"
# Explicit local-demo payment opt-in, limited to approved test accounts.
DEMO_USERS_FILE="$ROOT/data/demo-payment-users.json"
[[ -f "$DEMO_USERS_FILE" ]] || fail 'demo payment account configuration is missing'
SMARTCART_DEMO_ALLOWED_UIDS="$("$PYTHON" -B - "$DEMO_USERS_FILE" <<'PYUIDS'
import json, sys
users = json.load(open(sys.argv[1]))
if not isinstance(users, list) or not users or any(
    not isinstance(uid, str) or not uid.strip() or ',' in uid or any(c.isspace() for c in uid)
    for uid in users
):
    raise SystemExit('Invalid demo payment account configuration')
print(','.join(users))
PYUIDS
)"
export SMARTCART_DEMO_PAYMENT=true SMARTCART_DEMO_ALLOWED_UIDS PYTHONDONTWRITEBYTECODE=1

local_probe() {
  "$PYTHON" -B - "$ORIGIN" <<'PY'
import json, sys
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
base = sys.argv[1]
try:
    with urlopen(base + '/health/ready', timeout=3) as response:
        ready = response.status == 200 and json.loads(response.read()).get('status') == 'ready'
except Exception:
    ready = False
try:
    req = Request(base + '/customer/register', data=b'{}', headers={'Content-Type':'application/json','X-Forwarded-Proto':'https'}, method='POST')
    with urlopen(req, timeout=3) as response:
        registration_route = response.status == 401
except HTTPError as error:
    registration_route = error.code == 401
except (URLError, TimeoutError, OSError):
    registration_route = False
raise SystemExit(0 if ready and registration_route else 1)
PY
}

LISTENERS="$(lsof -nP -t -iTCP:"$SMARTCART_API_PORT" -sTCP:LISTEN 2>/dev/null | sort -u || true)"
if [[ -n "$LISTENERS" ]]; then
  CORRECT=1
  for pid in $LISTENERS; do
    command_line="$(/bin/ps -p "$pid" -o command= 2>/dev/null || true)"
    process_env="$(/bin/ps eww -p "$pid" -o command= 2>/dev/null || true)"
    case "$command_line" in
      *'-m edge.cloud.run'*) ;;
      *Python*' -B -')
        # Earlier manual-demo sessions launched the same cloud composition
        # from Python stdin. Require this workspace plus all config/route checks.
        process_cwd="$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')"
        [[ "$process_cwd" == "$ROOT" ]] || CORRECT=0
        ;;
      *) CORRECT=0 ;;
    esac
    [[ "$process_env" == *"SMARTCART_DATABASE_PATH=$EXPECTED_DB"* ]] || CORRECT=0
    [[ "$process_env" == *"SMARTCART_FIREBASE_URL=$SMARTCART_FIREBASE_URL"* ]] || CORRECT=0
    [[ "$process_env" == *"SMARTCART_DEMO_PAYMENT=true"* ]] || CORRECT=0
    [[ "$process_env" == *"SMARTCART_DEMO_ALLOWED_UIDS=$SMARTCART_DEMO_ALLOWED_UIDS"* ]] || CORRECT=0
  done
  if [[ "$CORRECT" == 1 ]] && local_probe; then
    printf 'Reusing verified SmartCart cloud API on port %s (expected database and customer-registration route confirmed).\n' "$SMARTCART_API_PORT"
  else
    printf 'Port %s is occupied by PID(s): %s\n' "$SMARTCART_API_PORT" "$(printf '%s' "$LISTENERS" | tr '\n' ' ')" >&2
    printf 'Listener command(s):\n' >&2
    for pid in $LISTENERS; do /bin/ps -p "$pid" -o pid= -o comm= -o command= 2>/dev/null >&2 || true; done
    fail 'the listener is not verified as this workspace’s correctly configured cloud API; it was left running and no duplicate was started'
  fi
else
  "$PYTHON" -B - "$SMARTCART_API_PORT" <<'PY' || fail 'backend port cannot be bound locally'
import socket, sys
sock=socket.socket()
try: sock.bind(('127.0.0.1', int(sys.argv[1])))
finally: sock.close()
PY
  STATE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/smartcart-manual-demo.XXXXXX")"
  chmod 700 "$STATE_DIR"
  printf 'Starting the customer-capable SmartCart backend on 127.0.0.1:%s with database %s ...\n' "$SMARTCART_API_PORT" "$SMARTCART_DATABASE_PATH"
  "$PYTHON" -B -m edge.cloud.run >"$STATE_DIR/backend.log" 2>&1 &
  BACKEND_PID=$!
  BACKEND_OWNED=1
  ready=0
  for _ in $(seq 1 60); do
    kill -0 "$BACKEND_PID" 2>/dev/null || break
    if local_probe; then ready=1; break; fi
    sleep 1
  done
  [[ "$ready" == 1 ]] || fail 'backend did not pass GET /health/ready and protected POST /customer/register route checks; startup log content is withheld'
  printf 'Backend ready; /customer/register is present and protected (unauthenticated probe returned 401).\n'
fi

STATE_DIR="${STATE_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/smartcart-manual-demo.XXXXXX")}"
chmod 700 "$STATE_DIR"
printf 'Starting private USB connection to the phone ...\n'
"$PYTHON" -B "$ROOT/scripts/manual-demo-usb-proxy.py" >"$STATE_DIR/usb-proxy.log" 2>&1 &
TUNNEL_PID=$!
"$ADB" -s "$DEVICE_ID" reverse tcp:5052 tcp:5052
TUNNEL_URL="http://127.0.0.1:5052"

"$PYTHON" -B - "$TUNNEL_URL" <<'PY' || fail 'private USB adapter did not pass the ready and protected customer-registration checks'
import json, ssl, sys, time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
try:
    import certifi
    context=ssl.create_default_context(cafile=certifi.where())
except ImportError:
    context=ssl.create_default_context()
base=sys.argv[1]
deadline=time.monotonic()+120
while time.monotonic()<deadline:
    try:
        with urlopen(base+'/health/ready', timeout=8, context=context) as response:
            ready=response.status == 200 and json.loads(response.read()).get('status') == 'ready'
        req=Request(base+'/customer/register', data=b'{}', headers={'Content-Type':'application/json','X-Forwarded-Proto':'https'}, method='POST')
        try:
            with urlopen(req, timeout=8, context=context) as response:
                protected=response.status == 401
        except HTTPError as error:
            protected=error.code == 401
        if ready and protected:
            print('Private USB backend checks passed: ready=200; unauthenticated customer registration=401.')
            raise SystemExit(0)
    except (HTTPError, URLError, TimeoutError, OSError, ValueError):
        pass
    time.sleep(2)
raise SystemExit(1)
PY

printf 'Running Flutter dependency resolution and debug APK build ...\n'
(cd "$ROOT/app" && "$FLUTTER" pub get)
(cd "$ROOT/app" && "$FLUTTER" build apk --debug --dart-define="SMARTCART_API_BASE_URL=$TUNNEL_URL" --dart-define=SMARTCART_DEMO_PAYMENT=true)
[[ -s "$APK" ]] || fail 'Flutter reported success but the expected debug APK is missing or empty'
if [[ -z "$AAPT" ]]; then
  AAPT="$(find "$ANDROID_SDK"/build-tools -type f -name aapt -print 2>/dev/null | sort | tail -n 1 || true)"
fi
[[ -x "$AAPT" ]] || fail 'Android aapt was not found; cannot verify the APK package ID'
PACKAGE_ID="$("$AAPT" dump badging "$APK" 2>/dev/null | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -n 1)"
[[ "$PACKAGE_ID" == 'com.smartcart.app' ]] || fail "built APK package ID mismatch (found ${PACKAGE_ID:-unknown})"
APK_SIZE="$(stat -f '%z' "$APK")"
APK_MTIME="$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S %Z' "$APK")"
APK_SHA="$(shasum -a 256 "$APK" | awk '{print $1}')"

printf '\nSMARTCART MANUAL DEMO READY\n'
printf 'Demo payments enabled for approved test accounts; no real money is charged.\n'
printf 'Backend health: ready at %s\n' "$ORIGIN"
printf 'Private USB API base URL: %s\n' "$TUNNEL_URL"
printf 'SQLite database: %s\n' "$SMARTCART_DATABASE_PATH"
printf 'Allowed cart IDs: %s\n' "$SMARTCART_ALLOWED_CARTS"
printf 'APK: %s\n' "$APK"
printf 'Package ID: %s\nAPK size: %s bytes\nAPK modified: %s\nAPK SHA-256: %s\n' "$PACKAGE_ID" "$APK_SIZE" "$APK_MTIME" "$APK_SHA"
"$ADB" -s "$DEVICE_ID" install -r "$APK"
"$ADB" -s "$DEVICE_ID" shell am start -n com.smartcart.app/.MainActivity
printf '\nAPK installed. Keep the USB cable connected. Sign in with the configured Firebase customer account, and pair %s. Wait for the phone to show Active Cart, then run in Terminal 2:\n' "$SMARTCART_CART_ID"
printf '  cd %q && ./scripts/start-manual-camera.sh %q\n' "$ROOT" "$SMARTCART_CART_ID"
printf '\nKeep this terminal open. Ctrl-C stops only the USB adapter and backend started by this invocation.\n'
while kill -0 "$TUNNEL_PID" 2>/dev/null; do
  if [[ "$BACKEND_OWNED" == 1 ]] && ! kill -0 "$BACKEND_PID" 2>/dev/null; then
    fail 'the backend stopped unexpectedly while the tunnel was running'
  fi
  sleep 1
done
fail 'private USB adapter stopped unexpectedly'
