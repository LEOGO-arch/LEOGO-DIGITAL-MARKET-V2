# Route, weight and volume delivery pricing

This extends the existing marketplace transaction. It does not replace payment verification, stock reservation, seller settlement, delivery custody or pickup handover.

## Pricing contract

- Seller product saves require an active county and a sub-county belonging to it, a positive approximate minimum/maximum weight in kg, and packaged length/width/height in cm for one sale unit. The package is saved atomically with the product and its variants. Existing products are not assigned invented measurements.
- PostgreSQL generates `volume_m3 = length_cm × width_cm × height_cm / 1,000,000`.
- For each dispatch county, sum `quantity × maximum approximate kg` and `quantity × packaged m³`. Repeated cart rows contribute their full quantity. Products with variants use the product's declared package profile; sellers must declare a range/dimensions covering the packaged variants.
- Routes are directional. Bands use `(minimum, maximum]`; the first band starts at zero. Both weight and volume require contiguous bands. Charge the higher of the matching weight charge and volume charge, then sum separate dispatch routes.
- For example, a route's weight band charges KSh 400 and its volume band KSh 600: the route charge is KSh 600. It is not KSh 1,000.
- Inter-county route charges include delivery to the selected destination. A cart also containing local-dispatch items adds the existing local/distance/pickup delivery component once. Pickup service percentages remain separate. Existing promotions/subsidies are checked after delivery pricing, as before.
- Local-only carts keep their existing delivery fees and timelines. Mixed carts retain the existing local delivery timeline as a minimum. Route durations and arrival ranges are shown in Kenya time.
- The server derives a pickup destination from the active station record, ignoring a conflicting customer county. Missing routes, missing remote package profiles, invalid destinations and band overflow block route-priced checkout with a clear error.

## Safe rollout

The feature branch is `feature/route-weight-volume-delivery`. Production release requires the authenticated regression gates in [route-delivery-regression.md](route-delivery-regression.md).

No active routes means existing delivery pricing stays in use. Admin saves a new route inactive by default. **Once any route is active, all inter-county checkout requires complete package profiles and matching active route coverage.** Collect seller measurements and configure the required routes before activation. No tariffs or delivery promises are invented by this migration.

The database migration is additive and refuses to patch checkout if the expected integration anchors have changed. New route/band tables have RLS and no direct client grants; authorized Admin RPCs audit changes. Sellers can read only their package profiles and save through validated operations. Historical orders retain immutable pricing/package snapshots, including charges before a delivery subsidy. Sorting parcels capture declared package weight and volume separately from measured weight.

Customer orders, seller order disclosures, Admin details and operational portals use an authorized snapshot RPC. Existing order IDs and the existing rider/sorting/pickup state machines remain authoritative.

## Verification

```sh
npm ci --ignore-scripts
npm run test:delivery
npm run test:delivery:regression
npx playwright install --with-deps chromium
npm run test:delivery:browser
```

Tests use isolated PostgreSQL and mocked browser RPCs; they never charge a payment or connect to production. `tests/route-delivery-staging.sql`, when present, is a separate staging-only rollback smoke test. Screenshots are saved under `.artifacts/route-delivery` (or the browser test's configured artifact directory).

## Deployment and rollback

Apply the reviewed migration to staging before authenticated checkout, payment and fulfilment testing. Apply to production only after those tests pass; release the matching frontend and invalidate script caches together. Old seller tabs must reload to supply mandatory package details. Keep routes inactive until an Admin explicitly confirms coverage.

For a pricing incident, deactivate routes through the audited editor; newly created orders then use the prior delivery path. Preserve all recorded order, payment and settlement history. Do not delete the new tables or rewrite frozen order snapshots. Deactivation does not remove mandatory seller package validation; reverting that requirement needs a reviewed forward migration and matching frontend change.

## Current environment evidence

Staging project `uxikemfrzqatsbqutida` has the migration installed with zero active routes. A second staging-only migration aligned the mixed-cart local ETA helper with the final feature SQL after the initial staging application. Production `dzdciuqkqixwutvtfotj` remains unchanged. The three existing seller/checkout/quote definitions matched between staging and production before this work.
