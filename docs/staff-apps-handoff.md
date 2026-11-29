# Barista and café owner handoff

The customer Flutter build opens only customer screens. Its Shelf API remains the shared transaction service. During integration, point both separate Flutter apps at the running customer API with `PHERK_API_BASE_URL`. Start a single API instance for a local demo and use the same MySQL schema throughout. The sibling repositories still need their own role-specific client review.

## Barista app

Sign in through `POST /api/v1/sessions` and use the café assignments from the returned user or `GET /api/v1/me`. A staff or manager account needs an assignment at the café in the URL.

To set up a login, run `dart run bin/create_staff.dart` from `pherkcoffee_customer`. The command reads the same `.env` as the API, lists café IDs, and prompts for an email. For a new account, enter its name and confirm the password at the hidden prompts. The password hash is stored on `accounts`, and the café assignment is stored on `staff`. An existing account keeps its current password and role. Start the shared API and sign in with the assigned email and password.

| Action | Route under `/api/v1/cafes/{cafeId}` |
| --- | --- |
| Resolve the customer's member QR or manual ID | `POST /members/lookup` with `qrPayload` or `memberId` |
| Record the receipt | `POST /purchases` with `memberId`, integer `amountCents`, and `receiptReference` |
| Preview a reward QR | `POST /redemption-preview` with `token` |
| Confirm after serving the reward | `POST /redemptions` with `token` |

Member QR payloads start with `PHERK_MEMBER:`. Keep manual ID entry available. A repeated receipt for the same member and amount returns the original purchase details with `replayed: true`. A conflicting receipt returns `RECEIPT_CONFLICT`. A reward code starts with `PHERK_REWARD:`. Confirm only after the barista reviews the reward and price. If confirmation is retried, an already committed request returns its existing redemption ID with `replayed: true`.

For the next client pass, verify camera permission and manual entry on the intended device, and clear the member, receipt and reward state when switching cafés. See [purchase recording](purchase-recording.md) for the receipt contract.

## Café owner app

A manager assignment for the selected café is required for all owner tools.

| Action | Route under `/api/v1/cafes/{cafeId}` |
| --- | --- |
| Read or update earning | `GET` or `PUT /earning-rule` |
| List or create rewards | `GET` or `POST /manage/rewards` |
| Edit, pause, or resume | `PATCH /manage/rewards/{rewardId}` |
| View metrics and recent activity | `GET /dashboard` |

Earning uses a positive integer `pointsPerDollar` and `FLOOR` or `HALF_UP` in `roundingMode`. A rule change affects subsequent receipts. Paused rewards disappear from the customer catalog. Repricing or pausing a reward invalidates pending confirmation at the counter. Review [reward management](reward-management.md) and verify the integration with both assigned and unassigned cafés.

## Shared review

Use the [review guide](sprint2-implementation.md) for demo accounts and the full purchase-to-redemption sequence. Finish the split by checking the sibling apps for their copied role switchers and ensuring both use the shared MySQL-backed API URL. Use the [Sprint 2 specification](sprint2-specification.md) for the original story acceptance criteria.
