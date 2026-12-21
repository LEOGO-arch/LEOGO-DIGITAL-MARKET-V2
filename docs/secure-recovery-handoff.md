# Password reset email — scanner-resistant handoff

The existing recovery template contains a valid ConfirmationURL. Outlook may disable links in junk mail; email scanners may consume the direct one-use Supabase link. This additive page does not alter existing customer, partner, staff or admin authentication code. It waits for a trusted click before forwarding the original, validated recovery link. The fragment is removed from browser history, no external assets/analytics are loaded, and arbitrary destinations are rejected. A scanner that actively simulates a trusted click could still consume the link, so this is mitigation, not a guarantee.

## Deployment sequence
1. Merge and deploy the page first, check HTTPS /auth/recovery/ shows an invalid/missing link state and no redirect.
2. In production Supabase Auth > Emails > Reset password, replace only the reset template body with docs/auth-reset-email-template.html. Keep the existing subject and SMTP. The Go template uses urlquery to encode the original ConfirmationURL inside a page fragment.
3. Send a fresh password-reset email for an authorized test account. Mark not junk if necessary; verify actual sender, SPF/DKIM/DMARC results, first click opens LEOGO page, Continue opens the existing appropriate reset form. Do not share or log the secret link. Verify admin, partner, staff independently with authorized test users, no changes to production user passwords without authorization.
4. Rollback: restore original reset template using href="{{ .ConfirmationURL }}". The page can remain deployed.
5. Audit Truehost DNS and actual email headers separately; do not modify MX or replace established SPF/DKIM without verifying all senders.

Run node --test tests/secure-recovery-handoff.cjs.
