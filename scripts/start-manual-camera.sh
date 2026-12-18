#!/usr/bin/env bash
# Validate an already-paired cart in the shared demo database, then start the
# existing manual camera + operator-weight runner.
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
PYTHON="${PYTHON:-/Users/Ankush/Desktop/smart-cart/.venv/bin/python}"
SMARTCART_FIREBASE_URL="${SMARTCART_FIREBASE_URL:-https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app}"
GOOGLE_APPLICATION_CREDENTIALS="${GOOGLE_APPLICATION_CREDENTIALS:-/Users/Ankush/Desktop/smart-cart/smartcart-16807-firebase-adminsdk-fbsvc-1ecfb44975.json}"
SMARTCART_DATABASE_PATH="${SMARTCART_DATABASE_PATH:-$ROOT/data/smartcart_demo.db}"
CART_ID="${1:-${SMARTCART_CART_ID:-CART-001}}"
if (( $# > 0 )); then shift; fi
EXPECTED_DB="$ROOT/data/smartcart_demo.db"

fail() { printf 'Camera runner not started: %s\n' "$1" >&2; exit 1; }
[[ -x "$PYTHON" ]] || fail 'the configured SmartCart Python environment is unavailable'
[[ "$SMARTCART_DATABASE_PATH" == "$EXPECTED_DB" && -f "$EXPECTED_DB" ]] || fail "the existing isolated demo database is unavailable or not selected: $EXPECTED_DB"
[[ -f "$ROOT/data/model_info/best.pt" ]] || fail 'the existing YOLO model is missing'
[[ -f "$GOOGLE_APPLICATION_CREDENTIALS" && -r "$GOOGLE_APPLICATION_CREDENTIALS" ]] || fail 'the external Firebase service-account file is unavailable or unreadable'
[[ "$SMARTCART_FIREBASE_URL" == 'https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app' ]] || fail 'the Firebase RTDB URL does not match the configured Flutter app'
[[ -n "$CART_ID" ]] || fail 'provide a cart ID, for example CART-001'

export PYTHONDONTWRITEBYTECODE=1 SMARTCART_DATABASE_PATH SMARTCART_FIREBASE_URL GOOGLE_APPLICATION_CREDENTIALS
if "$PYTHON" -B - "$EXPECTED_DB" "$CART_ID" <<'PY'
import sqlite3, sys
path, cart_id=sys.argv[1:]
try:
    db=sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    rows=db.execute('SELECT session_id FROM sessions WHERE cart_id=? AND end_time IS NULL ORDER BY session_id',(cart_id,)).fetchall()
    db.close()
except Exception:
    raise SystemExit(1)
if len(rows) > 1:
    print(f"Multiple active sessions found for cart {cart_id!r}; operator inspection is required.")
    raise SystemExit(2)
if not rows:
    print(f"Cart {cart_id} is free. Camera will wait until you pair it in the phone app.")
else:
    print(f'Active SQLite session confirmed for {cart_id}; starting camera runner.')
PY
then
  :
else
  status=$?
  if (( status == 2 )); then exit 2; fi
  fail 'the database could not be checked read-only'
fi
cd "$ROOT"
exec "$PYTHON" -B -m demo.manual_camera_weight_demo --cart-id "$CART_ID" "$@"
