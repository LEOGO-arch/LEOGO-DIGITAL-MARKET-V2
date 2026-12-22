# PR #418 review and safest follow-up

The original PR is merged and deployed at `https://leogo.co.ke`: merge `0ad26ff85c20e74eedc15425cdbdf6c8335816c1`, successful Pages run `50977428908`. This separate follow-up on `fix/delivery-418-readiness` is **not deployed**. Production was inspected read-only; no production changes or pricing-route activation occurred during this review.

| Request | Finding and follow-up |
| --- | --- |
| Route activation | Removed the global switch from the follow-up. Every directional route is independent. Missing/inactive route, incomplete remote package or band overflow returns quotation required, without prices/dates. Read-only quotes have no payable total; the frontend stops payment progression and direct order RPCs independently reject it before order insertion or stock reservation. Customers contact LEOGO for a quotation. |
| Seller registration | HTML already required geography, but disabled selectors and direct REST writes needed defense. Client membership checks now run before document upload. A database trigger validates active geography, resolves canonical legacy names to existing codes and rejects cross-county sub-counties. Unrelated legacy status changes remain possible. |
| Admin readiness | Added a bounded, permission-checked, paginated report of products lacking weight or dimensions. Missing fields are explicit; measurements are never guessed and customer/contact information is excluded. |
| Unknown destination | Fixed blank selects being read as all option labels, guarded placeholders, labelled general estimates and invalidated stale responses. Null amounts/minutes cannot become free delivery or immediate arrival. |
| Staging lifecycle | Prepared real-JWT HTTP checkout, payment-evidence, two-person sorting, Rider, Pickup photo/handover and seller settlement journeys. Execution was interrupted before completion. **They are not verified or reported as passed.** The harness does not call a real payment provider. |
| Earlier failures | All 42 were investigated. 39 were repaired in tests only; 3 remain visible. See `regression-418-investigation.md` for each disposition. No skipped/XFAIL tests or unrelated production-function edits were used to obtain results. |
| Documentation | Corrected earlier draft-only and “production unchanged” statements. The original feature is deployed; this follow-up is not. |
| Activation | Both staging and production pricing routes remain inactive. Admin must confirm coverage, measurements and timelines first. |

## Verification

- Released migration: **59** isolated PostgreSQL assertions pass.
- Follow-up migration: **26** isolated PostgreSQL assertions pass, covering route independence, higher charge, safe missing/overflow states, direct checkout rejection, unchanged stock/order counts on rejection, local fee preservation, registration geography and report authorization/pagination.
- UI/checkout/registration tests pass: blank/placeholder destinations, stale responses, null/quotation suppression, text-only Admin pagination, payment progression blocked on unknown prices, and membership checks before uploads.
- Existing baseline: **96/99 test files pass; 3 still fail.** Two expect a missing Seller storefront-share control. One expects thermal receipt layout values that differ from the current renderer. They remain red for review.
- These local checks do not establish that the complete authenticated staging payment and delivery lifecycle works.

## Fixture safety

Cohort `QA418-BCA6A5FB` created eight isolated staging identities and associated fixture records. After interruption, all eight were banned, sessions revoked, Admin/staff/seller/Pickup roles disabled, fixture product/subscription disabled and fixture centers/custody route deactivated. Financial setup history was preserved. Read-back confirmed **8 banned identities, 0 sessions, 0 fixture orders, 0 fixture settlements, 0 active pricing routes**.

The setup SQL and `tests/route-delivery-staging-e2e.py` are preparation, not passing evidence. The ignored mode-0600 credential file is never committed. A later run needs a new isolated cohort and subsequent deactivation. Do not reuse production accounts or send real payments.

## Remaining release gates

Complete authenticated staging journeys, resolve or explicitly review remaining regression discrepancies, and obtain Admin readiness confirmation before another production deployment or pricing-route activation. Do not substitute local tests or earlier static asset checks for these gates. The owner requested findings before further production deployment; this branch stays undeployed pending review.
