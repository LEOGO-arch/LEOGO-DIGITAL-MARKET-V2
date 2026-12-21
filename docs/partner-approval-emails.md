# Partner approval email notifications

This additive migration queues transactional emails through the existing `order_email_outbox` and deployed `send-order-email` worker. It intentionally reuses the existing `admin_custom` email template (purpose `partner_approval`) so no worker deployment or SMTP credential change is needed. The configured email sender remains the current sender until the official Truehost routing migration is tested and enabled. When PR #410 is activated, map this purpose to notification@leogo.co.ke after verification.

## Events (27 routes)
- seller_accounts.application_status → approved: Seller account
- seller_products.product_approval_status → approved: Product listing
- seller_products.flash_sale_status → approved: Product flash sale
- service_provider_accounts.application_status → approved: Service Provider account
- service_provider_services.approval_status → approved: Service listing
- service_provider_services.flash_sale_status → approved: Service flash sale
- transport_provider_accounts.application_status → approved: Transport Provider account
- transport_provider_vehicles.approval_status → approved: Vehicle registration
- pickup_station_applications.application_status → approved: Pickup Station application
- accommodation_hosts.verification_status → approved: Accommodation Provider account
- accommodation_properties.approval_status → approved: Property listing
- accommodation_units.approval_status → approved: Accommodation unit
- cyber_provider_accounts.application_status → approved: Cyber and Branding Provider account
- cyber_products.approval_status → approved: Product listing
- cyber_services.approval_status → approved: Service listing
- cyber_services.flash_sale_status → approved: Service flash sale
- health_medicine_accounts.application_status → approved: Partner account
- health_medicine_products.approval_status → approved: Submitted listing
- health_specialist_services.approval_status → approved: Submitted service
- premium_profiles.application_status → approved: Partner account
- market_day_offers.approval_status → approved: Market Day offer
- partner_profile_change_requests.status → approved: Profile change
- advertisement_requests.status → approved: Advertisement request
- seller_settlement_accounts.status → approved: Settlement account
- service_provider_settlement_accounts.status → approved: Settlement account
- transport_provider_settlement_accounts.status → approved: Settlement account
- partner_billing_payments.payment_status → confirmed: Partner billing payment

New approval transitions only, including approved-on-insert by an authorized admin. Rejected, submitted, under-review and unchanged approved statuses are not emailed. No retrospective emails. Advertisements are limited to users who have a partner account/application; other customer approvals are not included. This does not activate lending or alter settlement, billing or approval rules. The recipient is the verified email in auth.users for the affected partner, not an address in the application or the reviewer. Missing/unverified emails are skipped. No approval notes, financial identifiers or private application data in the email.

The private trigger verifies an active admin actor, does not grant any new user-facing RPC permissions, and is not executable by anon/authenticated. It uses a unique outbox event per record/status column/transaction; unchanged approvals are ignored. Reapproval in a later transaction may legitimately generate a new email. SMTP delivery and retries remain governed by the existing worker; queue deduplication is not exactly-once transport. Failures do not block the business approval.

## Verification and rollout
- Apply the migration on staging, ensure 27 triggers exist, and check anon/authenticated cannot execute the trigger function.
- Run `tests/partner-approval-emails-staging.sql` on the isolated staging project with sender disabled. It checks seller account/product and advertisement transitions, correct email recipient, non-admin/negative cases, duplicate prevention and rollback. It must never be run on production.
- Production: apply after approval, then manually verify an authorized test partner receives a new approval email. Do not change SMTP or trigger historic approvals for testing. Existing Auth security and password recovery templates are separate.
- Rollback: drop only triggers attached to private.queue_partner_approval_email(); keep historical outbox data unchanged. Remove function/index only after verifying no dependencies.
