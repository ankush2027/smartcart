# SmartCart manual camera demo

## Start the phone backend and build

Run in Terminal 1 from this isolated workspace:

```sh
cd /Users/Ankush/Desktop/smartcart-manual-demo
./scripts/start-manual-demo.sh
```

The launcher verifies the existing SQLite database and project assets, starts the customer-capable cloud API on loopback port 5052 by default, creates a Cloudflare Quick Tunnel, checks public readiness and the protected customer-registration route, then builds a debug APK with that run's HTTPS URL. The default pairing allowlist is `CART-001` through `CART-005`. A Quick Tunnel URL changes between runs; use the URL printed by the current launch.

The API verifies Firebase ID tokens. `POST /customer/register` uses the verified customer UID and is idempotent. A temporary registration failure leaves the Firebase session active and is shown in the customer app with a retry action. The app subscribes to that customer's Firebase session; pairing is not shown as active until live session data arrives.

## Sign in

The first screen offers **Customer Login** and **Manager Login**. Both use Firebase email and password. New accounts can be created from Customer Login and are assigned customer access by Firebase's default role mapping. Manager access requires the verified Firebase ID token custom claim `role=manager`; selecting Manager Login does not grant manager access. Keep existing Firebase manager accounts and their claims unchanged.

## Pair and start the camera

After installing the APK built by Terminal 1, sign in as a customer, enter an enabled cart ID, and tap **Connect Cart**. Wait for the app to show the live active cart. Then run in Terminal 2:

```sh
cd /Users/Ankush/Desktop/smartcart-manual-demo
./scripts/start-manual-camera.sh CART-001
```

The camera runner checks the same isolated SQLite file as the backend and refuses to start unless exactly one active session exists for that cart. Change the argument to `CART-002` through `CART-005` for another configured cart. Do not create a session manually to bypass pairing.

Keep Terminal 1 open while the phone and camera runner use its current HTTPS URL. Ctrl-C in Terminal 1 stops only the backend and tunnel started by that invocation. The service-account JSON remains at its external path and must not be copied into this repository.

## Verification limits

Automated tests use temporary SQLite databases and fake Firebase services. They do not verify deployed Firebase Realtime Database security rules, live manager custom claims, a real account, or the phone-to-camera flow. Confirm those with the actual configured phone and Firebase project before calling the end-to-end demo verified.
