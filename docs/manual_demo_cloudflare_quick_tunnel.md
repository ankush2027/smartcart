# Manual demo Cloudflare Quick Tunnel

This launcher starts the existing manual-demo API on loopback port `5050`,
then starts `cloudflared tunnel --protocol http2 --url
http://127.0.0.1:5050`. It obtains the actual ephemeral `trycloudflare.com`
hostname from cloudflared output and checks it over public HTTPS before showing
the URL. The backend's API has no health endpoint; the check uses `GET
/pair-cart` and expects the route's `405 Method Not Allowed` response with
`Allow: POST`. This confirms the request reached the backend without attempting
to pair a customer.

The previous hardware branch's standalone `scripts/demo-tunnel.sh` currently
exits immediately and directs users to `scripts/smartcart.sh demo`. That
orchestrator starts the 5001 backend, checks its `/health/live` and
`/health/ready` endpoints plus its local-only 5002 attestation service, then
starts a Quick Tunnel and polls public `/health/ready`. The raw tunnel command
uses `cloudflared tunnel --protocol http2 --url`. The 5002 attestation port is
not exposed through Cloudflare. Its `docs/local_demo_startup.md` documents a
separate named-tunnel setup; the Quick Tunnel guide is
`docs/smartcart_demo_workflow.md`. The manual API does not implement the old
attestation or health services, so this launcher probes its actual route.

## Requirements

- The isolated workspace contains `data/smartcart_demo.db`,
  `data/model_info/best.pt`, and `app/android/app/google-services.json`.
- `cloudflared` is installed and on `PATH`.
- `PYTHON` points to the existing SmartCart Python environment. The default is
  `/Users/Ankush/Desktop/smart-cart/.venv/bin/python`.
- `GOOGLE_APPLICATION_CREDENTIALS` points to the external Firebase Admin
  service-account JSON. The script can default to the existing file under the
  original workspace but never reads or prints its private key.
- Port `5050` is free. The script refuses to stop or replace an unknown
  listener.

The Quick Tunnel URL is public to anyone who obtains it and changes every time
the tunnel restarts. The backend keeps its existing Firebase authentication on
customer operations. Firebase credentials stay on the Mac; cloudflared forwards
HTTP traffic to the loopback backend and does not receive the service-account
JSON.

## Start

From the isolated workspace:

```sh
export SMARTCART_FIREBASE_URL='https://smartcart-16807-default-rtdb.asia-southeast1.firebasedatabase.app'
export GOOGLE_APPLICATION_CREDENTIALS='/Users/Ankush/Desktop/smart-cart/smartcart-16807-firebase-adminsdk-fbsvc-1ecfb44975.json'
export SMARTCART_DATABASE_PATH="$PWD/data/smartcart_demo.db"
bash scripts/manual-demo-quick-tunnel.sh
```

Keep this terminal open. The script prints the live HTTPS tunnel URL only after
the local API and public HTTPS route have passed their checks. Press Ctrl-C to
stop both child processes.

## Build the Flutter debug APK

Use the exact URL printed as `Flutter API base URL`:

```sh
cd app
/Users/Ankush/flutter/bin/flutter pub get
/Users/Ankush/flutter/bin/flutter build apk --debug \
  --dart-define=SMARTCART_API_BASE_URL='https://<actual-trycloudflare-host>.trycloudflare.com'
```

Replace the example value with the actual URL from the running launcher. Do not
build against a URL copied from an earlier Quick Tunnel run.
