# PherkCoffee Customer

Find participating cafés, earn points on purchases, and redeem rewards from your phone.

**[Open PherkCoffee Customer](https://pherkcoffee-customer.vercel.app)**

Open the link in your phone's browser. On a wider screen, the app shows a message asking you to switch to a smartphone.

## Join a café and earn points

1. Open **Discover** to browse participating cafés and see their rewards.
2. Create an account or sign in, then open a café and tap **Join café**.
3. At checkout, open that café from **My cafés** and tap **Show member QR**. Let the cashier scan it or read the member ID shown with the code.
4. Once the cashier records the purchase, check your balance under **My cafés** or find the transaction in **Activity**. Each café has its own points balance and earning rules.

## Redeem a reward

Open the café, choose a reward you have enough points for, and tap **Redeem**. Show the reward QR to the cashier before it expires. If they need to enter it manually, tap **Copy reward code**. Your points are deducted when the cashier confirms the redemption. If your screen is still waiting afterward, tap **Check reward status**.

Use **Activity** to review purchases and redemptions. Open **Account** to manage your profile or sign out.

## Developer notes

This repository contains the Flutter customer app and the shared Dart and MySQL API. [Staff apps handoff](docs/staff-apps-handoff.md)

### Run locally

Start MySQL and create an empty schema. If you don't have a local `.env`, copy `.env.example` to `.env` and set the database connection values. From this repository, run `flutter pub get`, then `dart run bin/server.dart`. The API applies pending migrations at startup. Run `flutter run` in a second terminal with your preferred device. Override the API origin with `--dart-define=PHERK_API_BASE_URL=<url>` when needed.

### Demo data and verification

Use a dedicated MySQL schema ending in `_demo`. With that schema selected in `.env`, start the API with `dart run bin/server.dart --seed-demo`. The review guide lists the fixture accounts and the purchase and redemption walkthrough. [Local review guide](docs/sprint2-implementation.md)
