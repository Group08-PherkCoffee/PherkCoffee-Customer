# Local Sprint 2 review

Start the [MySQL-backed API with a dedicated demo schema](../README.md#demo-data-and-verification). Run the customer app on Android or iOS and point the barista and owner builds at the same API. If a staff app uses a browser, include its origin in `PHERK_WEB_ORIGINS`.

## Demo accounts

Each review account uses `Coffee123!`.

| Account | Fixture |
| --- | --- |
| `customer@demo.test` | Bloom & Bean and Riverstone memberships |
| `newcustomer@demo.test` | No membership |
| `cashier@demo.test` | Bloom & Bean staff |
| `owner@demo.test` | Bloom & Bean manager |
| `other-owner@demo.test` | Riverstone manager |

## Walkthrough

1. Sign in as the customer. Bloom & Bean starts at 0 points and Riverstone at 10.
2. Open Bloom & Bean from My cafés and show member ID `M1028`. The barista scans it or enters it manually and records a $24.75 purchase with a fresh receipt. Check that the award is 24 points. Submit the same receipt again and check that it replays.
3. Refresh the café, then redeem the 20-point iced latte. The customer shows the reward QR. Check that the balance stays at 24 while the code is pending.
4. Preview and confirm as the barista. The customer sees the confirmation on the QR screen. On returning to the café or opening Activity, Bloom & Bean shows 4 points. Check that Riverstone still shows 10.
5. Submit the same confirmation again and check that no additional points are deducted. An owner can also check that Bloom & Bean gained one purchase, 24 lifetime points issued, and one confirmed redemption.
6. Run [reconciliation.sql](reconciliation.sql). All checks should return zero rows.

The API issues reward codes using the configured lifetime and supports per-café activity pagination. MySQL transactions take a row lock on the café before shared writes. Activity reads use a consistent transaction snapshot. The server uses integer cents for purchase storage and calculation. The existing SQLite runtime data needs a separate verified migration if the team wants to retain it.
