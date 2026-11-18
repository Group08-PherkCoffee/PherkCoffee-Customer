# Purchase recording

The [staff handoff](staff-apps-handoff.md#barista-app) identifies the barista client and its API routes.

Send a café-scoped `POST /api/v1/cafes/{cafeId}/purchases` with the bearer session and `memberId`, `amountCents`, and `receiptReference`. The server trims and uppercases the receipt key, uses the current earning rule, and saves the applied rate and rounding mode. It stores the purchase, cached balance change, and nonzero ledger entry in one transaction. A zero-point purchase still has a purchase record.

For an identical retry, the API returns HTTP 200, `replayed: true`, and the saved purchase ID and award. The accompanying points balance reflects the member's current balance. A different amount or member on the same café receipt returns HTTP 409 with `RECEIPT_CONFLICT`.

Run the API regression tests in `test/backend/purchase_api_test.dart` and the [MySQL review walkthrough](sprint2-implementation.md).
