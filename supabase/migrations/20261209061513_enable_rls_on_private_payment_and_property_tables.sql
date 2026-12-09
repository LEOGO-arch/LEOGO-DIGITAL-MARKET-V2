set local lock_timeout = '3s';

alter table private.payment_verification_evidence enable row level security;
alter table private.vacant_house_private_details enable row level security;

-- Direct client access is denied. Existing server-side access runs through
-- the table owner or a trusted service role, with authorization at the RPC.
drop policy if exists payment_evidence_deny_client_access on private.payment_verification_evidence;
create policy payment_evidence_deny_client_access
  on private.payment_verification_evidence as restrictive
  for all to anon, authenticated
  using (false) with check (false);

drop policy if exists vacant_house_details_deny_client_access on private.vacant_house_private_details;
create policy vacant_house_details_deny_client_access
  on private.vacant_house_private_details as restrictive
  for all to anon, authenticated
  using (false) with check (false);
