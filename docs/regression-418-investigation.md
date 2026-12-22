# PR #418 regression investigation

## Scope and evidence

Investigated all 42 previously failing existing JavaScript test files against the released PR #418 checkout. Repairs affect tests and their doubles only; this investigation changes no unrelated production function. Baseline: 57/99 pass and 42 fail. Current: **96/99 pass and 3 fail**; **39 of 42 original failures repaired**. These are file-level source/unit results, not authenticated end-to-end coverage.

No test was removed, skipped, marked expected-failure or changed to ignore its exit code. The three remaining failures stay visible. Original/current raw diagnostics are ignored local artifacts `.artifacts/regression-418-before.json` and `.artifacts/regression-418-after.json`.

Most failures pin obsolete cache query strings from the feature that originally added the test. Later shared-asset deployments make those simultaneous historical versions contradictory. Expectations now match checked-in HTML; feature controls, RPCs, authorization/privacy boundaries and payment safeguards remain asserted. No production cache version or implementation was modified to satisfy a test.

Other repairs fix test syntax, complete DOM/auth doubles, or follow a newer already-committed contract with meaningful replacement assertions. The rent preference test additionally executes the real cadence helper; the Health OTC test checks the complete pharmaceutical/non-OTC guard.

## All 42 dispositions

| Existing test | Result | Evidence and narrow repair |
|---|---|---|
| accommodation-subscription-placement.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| admin-customer-messaging.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| admin-financial-service-accommodation.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| admin-network-overview.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| admin-pickup-handover-evidence.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| admin-pickup-parcel-report.test.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| advert-video-on-demand.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| advertisement-request-video-delivery.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| advertisement-three-second-popup.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| all-partner-storefront-share.cjs | **FAIL retained** | FAIL retained: current Seller product renderer lacks a Share Seller storefront action; product-specific sharing remains. Separate product decision/restoration needed. |
| assisted-shopping-shortcuts.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| assisted-shopping.cjs | PASS | Historical Customer/Admin/Staff asset and shared PDF cache versions changed; all RPC, consent and safety assertions retained. |
| checkout-compact-payment.cjs | PASS | Current guard permits verified Wallet checkout as well as backend-gated COD to omit external proof. Require both exclusions and supply Wallet readiness state in the view harness. |
| customer-delivery-zone-fee-eta.cjs | PASS | Three maximum-duration inputs were renamed and productEstimate was added to exports. Assert the actual three-way maximum and complete export list. |
| customer-global-search.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| customer-phone-otp-login.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| customer-share-product-link.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| ga4-analytics.test.mjs | PASS | DOM double lacked querySelector used by consent footer placement. Added missing no-footer API; all four consent/privacy tests execute and pass. |
| health-cart-prescription-upload.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| health-marketplace-loading.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| health-medicine-partner-v1.cjs | PASS | The test itself contained an unterminated Health global-search string. Repair syntax so existing category/security/production parse checks execute. |
| health-otc-cart-v2.cjs | PASS | Safeguard uses v_product rather than p. Now assert the full pharmaceutical-and-non-OTC rejection guard; prescription and Seller separation checks retained. |
| health-specialist-booking-v1.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| notification-realtime-refresh.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| order-address-summary-regression.test.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| order-lifecycle-emails.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| order-summary-80mm-thermal-regression.test.cjs | **FAIL retained** | FAIL retained: historical 72 mm receipt/19mm QR/fonts/short-page fitting differ from current 76 mm receipt/23mm QR and revised sizing. Print acceptance needs review; no receipt redesign. |
| pickup-notification-realtime.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| pickup-station-scan-queues.test.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| premium-cyber-subscription-placement.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| premium-profile-admin-mobile.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| property-sale-rent.cjs | PASS | Sold is now an owner select option rather than a data-status button. Check both Sold option and restoration of selected Sold state. |
| public-partner-storefront-share.cjs | **FAIL retained** | FAIL retained: same absent Seller storefront initiating control. Seller incoming deep-link handling exists; no unrelated UI change made. |
| referral-share-earn-v1.cjs | PASS | Statement copy describes separate cash/reward balances. Assert vouchers/redemptions/restorations and explicit non-mixing with savings cash rather than obsolete wording. |
| rent-advance-staging.cjs | PASS | UI 12 months membership is equivalent to 1 year; retain SQL1year eligibility and no-real-money assertions. |
| rent-instalment-preferences.cjs | PASS | Existing20261123 migration replaced upper bound with cadence minimums. Assert newer migration and execute real helper for daily/weekly/monthly, rounding and invalid inputs; retain history checks. |
| runtime-auth-guards-oct05.cjs | PASS | Admin loader now has single-flight state and direct RPCs. Execute actual loader with RPC counters and valid operations payload; signed-out/expired/approved expectations retained. |
| shipping-moq.cjs | PASS | Added missing DOM event/image helpers. Truly group-only fixture disables both local and international ordinary modes. All eight product/MOQ cases pass. |
| staff-location-assignment.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| system-diagnostics-phase4-regression.test.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| transport-sidebar-subscription-layout.cjs | PASS | Historical asset version(s) differ from checked-in HTML. Update explicit cache expectation only; retain existing feature and security assertions. |
| vacant-houses-marketplace.cjs | PASS | Existing rent/sale extension uses property marketplace RPC and new viewing-fee copy. Assert current feed and rent/deposit/purchase exclusions; privacy/payment gates retained. |

## Remaining concerns

- Two tests identify one unresolved Seller storefront sharing control/contract discrepancy. Product-specific sharing and incoming Seller deep links are different paths; do not claim those are broken or change them casually. Preserve these failures until expected product behavior is confirmed.
- One thermal test identifies a print acceptance/layout discrepancy. Measure browser/physical output before changing numeric expectations or the renderer. This shipping task must not redesign the unrelated receipt.
- These 99 source/unit results do not establish authenticated payment, custody or settlement success. Those need separate staging evidence.

## Reproduce without hiding failures

Run `node scripts/run-regression-418.cjs`. It executes the fixed 99-file historical manifest in `tests/fixtures/regression-418-baseline.json` (no filename can silently disappear from the comparison), lists additional new tests to run separately, records stdout/stderr/exit status to `.artifacts/regression-418-results.json`, and exits nonzero if any file fails. The expected current exit status is1 because 3 tests still fail. Override the JSON path with `REGRESSION_418_OUTPUT` if needed.

Direct repaired runtime cases: `node tests/ga4-analytics.test.mjs`, `node tests/runtime-auth-guards-oct05.cjs`, and `node tests/shipping-moq.cjs`. Do not use `|| true`, filter failures from the result or call this partially passing suite green.
