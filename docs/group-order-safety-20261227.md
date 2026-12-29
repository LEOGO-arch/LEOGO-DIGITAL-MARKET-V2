# Group / Global Order stabilization (27 December 2026)

Scope: only Group Order collections, receipt, refund and earnings. Normal marketplace orders, Weekend Shopping, Savings Wallet, loan and rent controls remain unchanged. No customer price or fee has been edited; no transfers are initiated by these functions.

- Secure customer join uses the active official marketplace Till and a destination snapshot. COD/Wallet/Paybill/Bank are not supported by this prepaid group flow. If official Till is unavailable, payment is disabled. Repeated identical claims are idempotent. Closed campaigns reject additional claims.
- Admin verifies exact amount, official receiving Till, normalized transaction reference, original payer and time against independently received provider evidence. Shared reconciliation registry prevents duplicate use. A receipt received after the successful campaign payment window requires manual reconciliation before release.
- MOQ, maximum quantities, immutable joined campaign prices, Admin confirmation and staged shipping remain. Close the window and reconcile all proofs before confirmation. Admin records the independently agreed seller net per unit at confirmation (no greater than group customer price); this does not change the customer price.
- Each paid customer confirms their own physical receipt from My Group Orders after Ready for Pickup. Admin cannot close the campaign until all paid customers confirm. Cancellation after any receipt is blocked for separate resolution.
- Failed/cancelled campaigns retain original verified receipts; Admin records an independently completed transfer of the full amount to the original payer. No automatic refunds. Exact reference is unique; no duplicate or excess refund.
- Delivered/collected, fully evidenced group participations add the snapshotted seller net to ordinary Seller Earnings Reports and payable balance exactly once. Existing approved settlement-account/reference controls apply. No automatic payout.
- Migration aborts if any old participation is present; reconcile first rather than inventing payment evidence. Production audit found zero group participations. Staging fixtures remain unchanged after tests.

## Verification

Run `tests/group-order-safety-regression.sql` against staging with active approved test seller/product, two test customers and test Super Admin. It creates synthetic Till and campaigns inside one rolled-back transaction and verifies 37 cases. Do not run against production. This supersedes the old pre-evidence `group-order-regression.sql` and `group-order-boundaries.sql` fixtures that deliberately used the former insecure RPC signatures.
Run `node tests/group-order-safety-browser.cjs` (Playwright) for mocked Customer/Admin controls, and existing delivery/browser/regression suites.
Live physical handover, refund recipient reconciliation and seller settlement should be rehearsed with actual authorized participants before commercial use.

## Reservations before M-Pesa payment

Customers reserve whole units before LEOGO displays the official Till and server-calculated amount. Holds last up to 10 minutes and end at campaign closing. For campaigns that close at MOQ, the reservation limit is the remaining MOQ. Holds reduce available capacity while they are active. They count toward MOQ only when a customer submits the payment reference and creates a participation.

Customers can reopen the hold or report an already-sent payment from My Group Orders. When a hold expires or the campaign or payment terms change before submission, a reported receipt goes to the Admin Group Orders payment queue. Finance verifies the actual Till receipt, then records a completed refund of the full verified amount to the original payer. Reporting and refunding these receipts leave seller eligibility and campaign quantities unaffected.

Apply `20261229183000_group_order_payment_reservations.sql` to staging before serving the matching customer and Admin assets. Run the Group Order and seller Group Order rollback suites. In two signed-in browser sessions, rehearse the last available unit and a receipt submitted after expiry. Verify the Admin review and refund workflow against approved test payment evidence before publishing a supervised campaign.

For production rollout, verify there are no open Group Order campaigns, apply the database migration first, and then deploy the matching frontend assets together. Check that a fresh customer page reserves units before showing the Till and that Admin can open the late-payment queue. If checkout needs to pause after release, pause campaign intake and retain the reservation data and Admin workflow for receipts already sent.
