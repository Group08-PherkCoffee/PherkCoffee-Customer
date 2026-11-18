# PherkCoffee Customer

PherkCoffee is a café loyalty app. Customers can discover participating cafés and browse their rewards before signing in. An account lets them join each café, show a member QR at checkout, track points by café, and generate single-use reward codes.

This repository contains the customer Flutter app for Android and iOS and the shared Loyalty API. The separate `pherkcoffee_barista` and `pherkcoffee_owner` apps can connect to the same API. The [staff handoff](docs/staff-apps-handoff.md) records the routes and integration work for those repositories. The [original Sprint 2 specification](docs/sprint2-specification.md) preserves the acceptance criteria and Jira references.

## Run locally

From `pherkcoffee_customer/` with Flutter and MySQL installed:

1. Start MySQL and create an empty schema, such as `pherkcoffee`. Use a MySQL account with access to that schema and permission to create its tables.
2. Copy `.env.example` to `.env` if it is missing. Set `PHERK_DB_NAME`, `PHERK_DB_USER`, and `PHERK_DB_PASSWORD`. The API loads the file from this directory and process environment variables take precedence. Values are literal text following `=`. Keep the file local. Flutter only needs the API URL.
3. Start the API. It applies missing versioned MySQL migrations on startup. Keep this terminal running while you use the app. Flutter connects to the API, which connects to MySQL.

   ```sh
   flutter pub get
   dart run bin/server.dart
   ```

4. Boot an Android emulator or iOS Simulator and run `flutter run` with that device selected. For the default API port, Android uses `http://10.0.2.2:8080` and iOS Simulator uses `http://127.0.0.1:8080` automatically. You can override either address using `--dart-define=PHERK_API_BASE_URL=...`.

For a physical test device on the same Wi-Fi, start the API with `PHERK_API_HOST=0.0.0.0` and pass the development computer's LAN address as `PHERK_API_BASE_URL`. Use a debug build for local HTTP and allow local network access if iOS prompts. Device releases should point to an HTTPS API.

`GET /health` checks the process. `GET /ready` checks the database connection. The example uses TLS for MySQL authentication. To verify a private CA, set `PHERK_DB_CA_FILE` to its PEM certificate.

## Demo data and verification

To load the review fixtures, create a dedicated schema whose name ends in `_demo` and run the API with that schema selected.

```sh
PHERK_DB_NAME=pherkcoffee_customer_demo dart run bin/server.dart --seed-demo
```

Sign in as `customer@demo.test` with the review password `Coffee123!`. Bloom & Bean starts at 0 points and Riverstone Café at 10. Sunday Roast is available to join. Rerunning the seed preserves existing balances and fixture records. Use a new empty demo schema to replay the original starting state. See the [review guide](docs/sprint2-implementation.md) for the integrated purchase and redemption walkthrough.

```sh
flutter analyze
flutter test --reporter expanded
flutter build apk --debug --dart-define=PHERK_API_BASE_URL=http://10.0.2.2:8080
flutter build ios --simulator
```

The automated suite uses an in-memory database for most API tests and mock HTTP responses for widget tests. Run the review guide against MySQL to check the real driver and transaction behavior. The [reconciliation SQL](docs/reconciliation.sql) can be run read-only against MySQL.

Existing SQLite files need a separate export, import, and reconciliation before any historical data can be used in MySQL. The customer client keeps the active bearer session in memory, so restarting the app requires signing in again.
