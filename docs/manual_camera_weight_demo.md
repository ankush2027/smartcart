# SmartCart manual camera demo

## What caused the earlier sign-in/pairing failure

The Flutter app initializes Firebase from `app/lib/firebase_options.dart` and
uses the Firebase project `smartcart-16807`. Its Android
`google-services.json` matches that project and package `com.smartcart.app`.
After Firebase accepts customer sign-in, `FirebaseAuthRepository` calls
`FirebaseCustomerRegistrar`, which requires an authenticated `POST
/customer/register` response with status 200. The prior
`scripts/manual-demo-quick-tunnel.sh` started `edge.api.run_server`; that basic
API defines `/pair-cart` but does not define `/customer/register`. Against that
server, registration returns 404 and the auth repository clears the local
Firebase sign-in, making the login flow appear to fail before pairing.

This source-level mismatch is corrected by the one-command launcher below: it
starts the existing `edge.cloud.run` composition, which includes both the
protected customer registration and pairing endpoints. It does not weaken
Firebase token verification, customer role checks, cart ownership checks, or
SQLite session invariants.

The actual Firebase email/password provider setting and the test account's
credentials cannot be established from source. No Android device/ADB was
available for this inspection, so a real phone sign-in is still required. The
backend health and endpoint checks do not simulate Firebase login or a live
phone session.

## Terminal 1 — start, tunnel, and build

From the isolated workspace, run one command:

```sh
cd /Users/Ankush/Desktop/smartcart-manual-demo
./scripts/start-manual-demo.sh
```

The launcher validates the existing database, five demo product classes,
model, Android Firebase project/package mapping, and external service-account
file without displaying its private key. It warns when the external credential
file is group/world-readable and never changes its permissions. It uses the
existing database `data/smartcart_demo.db`, starts the customer-capable backend
on loopback port
5051, starts Cloudflare Quick Tunnel, checks public `/health/ready` and the
protected `/customer/register` route, then runs `flutter pub get` and builds a
debug APK with the newly issued tunnel URL. The URL is ephemeral; do not reuse
an APK or URL from an earlier launcher run.

Port 5050 is currently occupied by the older `edge.api.run_server`, whose
`/customer/register` and `/health/ready` routes both return 404; the launcher
leaves it untouched and uses 5051 by default. If the selected port is occupied,
the launcher checks the process command, configured database/Firebase
environment, backend readiness, and protected registration
route. It reuses only a verified matching cloud API. Otherwise it reports the
listener and stops without killing it or starting a duplicate. Set
`SMARTCART_API_PORT=<free-port>` before launching if you intentionally want a
different local port.

Wait for `SMARTCART MANUAL DEMO READY` and the exact APK path. Install that APK
on the phone, then open SmartCart and sign in with the customer account
configured for the `smartcart-16807` Firebase project. In **No active cart**,
enter the printed cart ID (default `CART-001`) and tap **Connect Cart**. Wait
for **Active Cart** and the bill screen before starting the camera runner.

The Firebase Auth email/password provider must be enabled for the project and
the account must be valid. A failed Firebase sign-in occurs before backend
registration; a successful Firebase sign-in followed by registration failure
is reported by the app as customer-account preparation failure. Pairing is a
separate authenticated request through the same tunnel.

## Terminal 2 — camera and operator-entered weight

Only after the phone shows the paired active cart, run:

```sh
cd /Users/Ankush/Desktop/smartcart-manual-demo
./scripts/start-manual-camera.sh CART-001
```

The wrapper checks that exactly one active session exists for that cart in the
same isolated SQLite database before it launches the existing
`demo.manual_camera_weight_demo` with `data/model_info/best.pt`. It uses the
external service-account path and same Firebase RTDB URL as Terminal 1. To
choose another already configured cart, pass its ID instead of `CART-001`.
The backend allowlist must include that ID.

For each recognized product episode, select its catalogue SKU, choose ADD or
REMOVE, and enter the exact signed manual demo weight shown by the runner:

| SKU | ADD | REMOVE |
|---|---:|---:|
| LIFEBUOY | `+40` g | `-40` g |
| MAGGI_5 | `+30` g | `-30` g |
| MAGGI_10 | `+57` g | `-57` g |
| COCA_COLA | `+256` g | `-256` g |
| LAYS_25G | `+25` g | `-25` g |

Accepted changes update SQLite billing and sync Firebase. The phone's active
cart screen should update the item quantity/line total and current bill total;
removing the final unit removes that line. This workflow uses operator-entered
weights and does not verify an HX711/load cell.

Keep Terminal 1 open throughout the demo. Press Ctrl-C there to stop only the
backend and tunnel processes started by that launcher invocation. Press `q` in
the camera window or Ctrl-C in Terminal 2 to stop the runner.

## Tests and limits

A successful launcher readiness check and APK build verify startup wiring, the
actual tunnel target, embedded API URL, and APK package ID. They do not prove
that Firebase Auth accepts a particular account, Firebase RTDB rules permit the
phone's own-session subscription, or the physical phone receives live bill
updates. Confirm those on the phone during the demo; do not treat them as
passed until observed.
