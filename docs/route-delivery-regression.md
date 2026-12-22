# Route, weight and volume delivery regression evidence

Baseline commit: `685d473` (before route pricing edits).

## Baseline JavaScript tests

Executed each of the 99 existing `tests/*.cjs` and `tests/*.mjs` files with Node.js v24.22.3. 57 passed and 42 failed. These failures predate the feature and must not be reported as introduced by it or hidden by changing unrelated expectations.

The focused existing COD fee hold, delivery duration, Market Day checkout, voucher checkout, sorting network, sorting last-mile bridge, wallet cash isolation and Admin security tests passed.

Baseline failing files (42):

- accommodation-subscription-placement.cjs
- admin-customer-messaging.cjs
- admin-financial-service-accommodation.cjs
- admin-network-overview.cjs
- admin-pickup-handover-evidence.cjs
- admin-pickup-parcel-report.test.cjs
- advert-video-on-demand.cjs
- advertisement-request-video-delivery.cjs
- advertisement-three-second-popup.cjs
- all-partner-storefront-share.cjs
- assisted-shopping-shortcuts.cjs
- assisted-shopping.cjs
- checkout-compact-payment.cjs
- customer-delivery-zone-fee-eta.cjs
- customer-global-search.cjs
- customer-phone-otp-login.cjs
- customer-share-product-link.cjs
- ga4-analytics.test.mjs
- health-cart-prescription-upload.cjs
- health-marketplace-loading.cjs
- health-medicine-partner-v1.cjs
- health-otc-cart-v2.cjs
- health-specialist-booking-v1.cjs
- notification-realtime-refresh.cjs
- order-address-summary-regression.test.cjs
- order-lifecycle-emails.cjs
- order-summary-80mm-thermal-regression.test.cjs
- pickup-notification-realtime.cjs
- pickup-station-scan-queues.test.cjs
- premium-cyber-subscription-placement.cjs
- premium-profile-admin-mobile.cjs
- property-sale-rent.cjs
- public-partner-storefront-share.cjs
- referral-share-earn-v1.cjs
- rent-advance-staging.cjs
- rent-instalment-preferences.cjs
- runtime-auth-guards-oct05.cjs
- shipping-moq.cjs
- staff-location-assignment.cjs
- system-diagnostics-phase4-regression.test.cjs
- transport-sidebar-subscription-layout.cjs
- vacant-houses-marketplace.cjs

Most fail exact historical cache-version checks. Other observed causes include incomplete DOM/auth test doubles (`querySelector`, `addEventListener`, `onAuthStateChange`), an outdated duration-expression assertion, and stale feature-contract expectations. This baseline does not establish those features work end to end.

After implementation, all 99 existing files were rerun: **57 passed, the same 42 failed, and no new failures were introduced.**

## Isolated PostgreSQL execution

`tests/route-delivery-database.cjs` uses the pinned PGlite development dependency (or `PGLITE_MODULE`). It never connects to Supabase. It loads the actual authoritative checkout and quote function definitions from the repository into minimal fixtures; unrelated notification, distance and promotion helpers are deliberately stubbed. Results establish behavior of the executed feature SQL under these fixtures, not full production integration. The actual seller-save transaction, COD order-insert trigger, and ETA settings function are also loaded from existing migrations.

Run:

```sh
PGLITE_MODULE=/path/to/node_modules/@electric-sql/pglite node tests/route-delivery-database.cjs
```

Latest result: **59 assertions passed** against the feature migration. Coverage includes weight/volume conversion and higher-price selection, inclusive band boundaries, duplicate quantity aggregation, overflow and bad-input rejection, package geography and ownership, seller save atomic rollback, direct-insert package enforcement, RLS and RPC permissions, Admin audit, pickup destination validation, inactive pickup rejection, actual checkout stock and seller subtotals, COD fee initialization, local fee preservation, quote/final-price equality, frozen order/sorting metadata, assigned-rider access, later rate changes, existing distance-price preservation and mixed-cart local ETA floors.

## JavaScript and browser checks

`npm run test:delivery` passes package validation/conversion, checkout totals, stale quote responses, quote failures, and authorized snapshot display response handling, plus the PostgreSQL assertions above. `npm run test:delivery:regression` passes the eight relevant existing contract checks.

`npm run test:delivery:browser` passes in Chromium at 390×844 and 1440×900: seller required fields, invalid weight range, generated volume, edit response/loading race, permission failure, reset recovery, customer quote/arrival labels, Admin save and permission rejection, and no horizontal overflow. The browser harness uses the real new modules in minimal page fixtures with mocked RPCs; it does not establish full authenticated production portal behavior. Screenshots were inspected under `.artifacts/route-delivery`.

## Staging verification

Installed on staging `uxikemfrzqatsbqutida`; verified package table, RLS on all three new tables, pin-aware quote signature, mixed-local ETA safeguard and zero active routes. A staging-only helper alignment migration reflects the final local ETA change. Production was subsequently migrated and deployed by explicit owner instruction: merge `0ad26ff85c20e74eedc15425cdbdf6c8335816c1`, Pages run `50977428908`. The readiness follow-up is not deployed.

Staging initially had six approved active nonvariant products, but no eligible subscribed normal product, no active Rider and no active Pickup Partner fixture. Those gaps prevent claiming complete authenticated checkout/payment/custody regression based on existing fixtures.

## Release limits

Authenticated browser journeys and production-like end-to-end seller → Admin → sorting → Rider → pickup, real payment verification, settlement and refund checks remain separate release gates. Static contract checks and isolated SQL tests alone do not satisfy them. No test in this document writes customer, wallet or payment data to production.

## Readiness review follow-up

All 42 baseline failures were investigated: 39 repaired in tests, 3 remain red, and the full baseline is 96/99 passing. See [the investigation](regression-418-investigation.md) and [the review report](delivery-418-review.md). Authenticated end-to-end tests were prepared but interrupted and are not passing evidence. The eight temporary staging identities are now banned and their sessions/operational access disabled; read-back verified zero fixture orders, settlements and active pricing routes. No further production changes were made.
