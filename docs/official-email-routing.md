# Official email routing — phase 1
This additive migration retains the existing Gmail configuration, outbox, order triggers, retries and Supabase Auth SMTP. Apply the SQL migration before deploying the worker. The admin Email Notifications panel selects existing categories; no category is selected by default. Selection is not proof of provider verification.

## Existing event routes
- Order lifecycle, pickup updates, partner approval notifications and test: notification@leogo.co.ke
- Admin security (not Auth): noreply@leogo.co.ke
- Customer-care custom messages: support@leogo.co.ke
- Opted-in promotional custom messages: marketing@leogo.co.ke

Partner approval emails from PR #412 use purpose partner_approval and route to notification. Other billing, accounts, finance, partner/staff events and credit are future integration work, not newly enqueued here. No lending activation or new marketing automation. Auth templates and SMTP stay separate.

## Activation gate
Confirm with Truehost that workplace.truehost.cloud supports implicit TLS on port 465, permits transactional traffic and allows the authenticated mailbox to send each proposed alias. Do not enable until confirmed. Configure these **Edge Function secrets** only (never GitHub or browser code):
- LEOGO_TRUEHOST_SMTP_ENABLED: true (leave unset until verified)
- LEOGO_TRUEHOST_SMTP_USER: actual support/info/finance mailbox address
- LEOGO_TRUEHOST_SMTP_PASSWORD: actual mailbox password
- LEOGO_TRUEHOST_VERIFIED_ALIASES: comma-separated local parts actually permitted for this authenticated user (e.g. notification,noreply)

The worker uses Truehost only if both the admin selected that alias and all server gates are satisfied. Otherwise existing Gmail remains the route. The worker never immediately resends through another provider after a send failure. Existing retries still apply; review SMTP failures/uncertain delivery before changing configuration. SMTP cannot guarantee exactly-once delivery across network failures; a job accepted by SMTP but not recorded remains sending for manual reconciliation rather than automatic resend.

## Validation and rollout
1. Apply SQL on staging; verify no anonymous RPC access, settings default empty, and service-role grants for the queue.
2. Run node --test tests/official-email-routing.test.mjs and syntax checks.
3. Verify staging dispatch points to staging before sending any test. Do not reuse production credentials or trigger existing queued mail.
4. After Truehost confirms, configure test mailbox credentials/verified alias in staging, select only notification, send to an authorised test recipient, verify headers and delivery.
5. Apply the migration in production before updating the function; first deploy with the secret gate disabled. Review logs, then opt in verified routes individually. Confirm registration/reset/security separately.
6. Rollback routing immediately by disabling LEOGO_TRUEHOST_SMTP_ENABLED or clearing selections; retain additive columns and audit history. Do not bulk-retry historical jobs.

The outbox records the last attempted sender/provider (not provider-verified From header); counts reflect the final status of jobs with those attempt fields. Existing sent records are not rewritten.

## Temporary support sender
Before activating the intended notification/noreply aliases, LEOGO can route the known transactional events above through the actual support mailbox. Once port 465 and authenticated sending are verified, select support in admin, configure support@leogo.co.ke as the SMTP user, list support in the verified aliases and set LEOGO_TRUEHOST_SUPPORT_INTERIM=true. Enable the master gate only after successful staging delivery. Promotions and unknown event types are not redirected to support. When the other aliases are verified, remove the interim flag and select the intended routes. Supabase Auth remains untouched.
