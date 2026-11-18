# Reward management

The owner app uses the [manager routes in the staff handoff](staff-apps-handoff.md#café-owner-app). The API resolves the bearer session and requires a manager assignment at the target café. It validates the reward name, optional description, positive integer points cost, and active state.

The customer sees active rewards in the café catalog. Requesting a QR saves the reward name and cost at issuance. Confirmation checks the café, expiration, current availability and price, and the current member balance. It writes the balance deduction, redemption, ledger entry, and code consumption together. Confirmed history uses the name saved with the request.

Run `test/backend/reward_api_test.dart` for the existing management and redemption contract tests.
