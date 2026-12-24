-- Wallet security hardening. No ledger, balance, credential or customer record is rewritten.
create table if not exists private.wallet_withdrawal_verifications(
 withdrawal_id uuid primary key references public.wallet_withdrawal_requests(id) on delete restrict,
 verified_by uuid references auth.users(id) on delete set null,
 verification_reference text not null check(char_length(verification_reference) between 6 and 120),
 verified_phone text not null,
 verified_at timestamptz not null default now()
);
alter table private.wallet_withdrawal_verifications enable row level security;
revoke all on private.wallet_withdrawal_verifications from public,anon,authenticated;

create or replace function private.wallet_normalize_contact_phone(p_phone text)
returns text language plpgsql immutable set search_path to '' as $$
declare v text:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
begin
 if length(v)=10 and left(v,1)='0' then v:='254'||substr(v,2); end if;
 if length(v) between 9 and 15 then return v; end if;
 return null;
end $$;
revoke all on function private.wallet_normalize_contact_phone(text) from public,anon,authenticated;

create or replace function private.guard_wallet_payment_evidence_reuse()
returns trigger language plpgsql security definer set search_path to '' as $$
declare v_ref text:=upper(btrim(coalesce(new.notification_reference,'')));
begin
 if v_ref='' then return new; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_ref,0));
 if exists(select 1 from private.payment_verification_evidence e
   where upper(btrim(e.notification_reference))=v_ref
     and (e.payment_kind='wallet_deposit' or new.payment_kind='wallet_deposit')
     and (e.payment_kind,e.payment_record_id) is distinct from (new.payment_kind,new.payment_record_id))
 or exists(select 1 from public.wallet_deposit_requests d
   where d.request_status='confirmed'
     and upper(split_part(regexp_replace(btrim(d.payment_reference),'[[:space:]]+',' ','g'),' ',1))=v_ref
     and (new.payment_kind<>'wallet_deposit' or d.id<>new.payment_record_id)) then
   raise exception 'This official payment reference has already been used for a different financial record';
 end if;
 return new;
end $$;
revoke all on function private.guard_wallet_payment_evidence_reuse() from public,anon,authenticated;
drop trigger if exists leogo_wallet_evidence_reuse_guard on private.payment_verification_evidence;
create trigger leogo_wallet_evidence_reuse_guard before insert on private.payment_verification_evidence
for each row execute function private.guard_wallet_payment_evidence_reuse();

CREATE OR REPLACE FUNCTION private.verify_wallet_withdrawal_pin(p_pin text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_record private.wallet_security_credentials%rowtype;
  v_attempts integer;
begin
  if v_user_id is null then return 'authentication_required'; end if;
  select * into v_record
  from private.wallet_security_credentials
  where user_id=v_user_id
  for update;
  if not found then return 'pin_not_set'; end if;
  if v_record.locked_until is not null and v_record.locked_until > now() then
    return 'pin_locked';
  end if;
  if p_pin is not null
    and extensions.crypt(p_pin,v_record.withdrawal_pin_hash)=v_record.withdrawal_pin_hash then
    update private.wallet_security_credentials
    set failed_attempts=0,locked_until=null
    where user_id=v_user_id;
    insert into private.wallet_pin_audit(user_id,event_type) values(v_user_id,'verified');
    return 'ok';
  end if;

  v_attempts := least(5,case when v_record.locked_until is not null and v_record.locked_until <= now() then 1 else v_record.failed_attempts+1 end);
  update private.wallet_security_credentials
  set failed_attempts=v_attempts,
      locked_until=case when v_attempts>=5 then now()+interval '30 minutes' else null end
  where user_id=v_user_id;
  insert into private.wallet_pin_audit(user_id,event_type)
  values(v_user_id,case when v_attempts>=5 then 'locked' else 'invalid' end);
  if v_attempts>=5 then return 'pin_locked'; end if;
  return 'invalid_pin';
end;
$function$;

CREATE OR REPLACE FUNCTION private.set_wallet_withdrawal_pin(p_new_pin text, p_current_pin text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_record private.wallet_security_credentials%rowtype;
  v_exists boolean := false;
  v_pin_result text;
begin
  if v_user_id is null then
    return jsonb_build_object('success',false,'code','authentication_required');
  end if;
  if p_new_pin is null or p_new_pin !~ '^[0-9]{4,6}$' then
    return jsonb_build_object('success',false,'code','invalid_format');
  end if;
  if p_new_pin ~ '^([0-9])\1+$' or strpos('0123456789012345',p_new_pin)>0 or strpos('9876543210987654',p_new_pin)>0 then
    return jsonb_build_object('success',false,'code','weak_pin');
  end if;
  if not exists (
    select 1 from public.wallet_accounts
    where user_id=v_user_id and account_status='active'
  ) then
    return jsonb_build_object('success',false,'code','wallet_not_active');
  end if;

  select * into v_record
  from private.wallet_security_credentials
  where user_id=v_user_id
  for update;
  v_exists := found;

  if v_exists then
    if v_record.locked_until is not null and v_record.locked_until > now() then
      return jsonb_build_object('success',false,'code','pin_locked','locked_until',v_record.locked_until);
    end if;
    v_pin_result:=private.verify_wallet_withdrawal_pin(p_current_pin);
    if v_pin_result<>'ok' then
      return jsonb_build_object('success',false,'code',case when v_pin_result='invalid_pin' then 'invalid_current_pin' else v_pin_result end);
    end if;
    update private.wallet_security_credentials
    set withdrawal_pin_hash=extensions.crypt(p_new_pin,extensions.gen_salt('bf',12)),
        pin_updated_at=now(), failed_attempts=0, locked_until=null
    where user_id=v_user_id;
    insert into private.wallet_pin_audit(user_id,event_type) values(v_user_id,'changed');
    return jsonb_build_object('success',true,'code','pin_changed');
  end if;

  insert into private.wallet_security_credentials(user_id,withdrawal_pin_hash)
  values(v_user_id,extensions.crypt(p_new_pin,extensions.gen_salt('bf',12)));
  insert into private.wallet_pin_audit(user_id,event_type) values(v_user_id,'created');
  return jsonb_build_object('success',true,'code','pin_created');
end;
$function$;

CREATE OR REPLACE FUNCTION private.submit_wallet_withdrawal(p_amount_kes numeric, p_settlement_method text, p_account_name text, p_account_number text, p_client_request_id uuid, p_pin text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_balance numeric(14,2);
  v_reserved numeric(14,2);
  v_phone text;
  v_request_id uuid;
  v_pin_result text;
  v_existing public.wallet_withdrawal_requests%rowtype;
begin
  if v_user_id is null then
    return jsonb_build_object('success',false,'code','authentication_required');
  end if;
  if p_amount_kes is null or p_amount_kes<=0 or p_amount_kes>10000000 or p_amount_kes<>round(p_amount_kes,2) then
    return jsonb_build_object('success',false,'code','invalid_amount');
  end if;
  if p_settlement_method not in ('mpesa','bank','sacco','other') then
    return jsonb_build_object('success',false,'code','invalid_settlement_method');
  end if;
  if char_length(btrim(coalesce(p_account_name,''))) not between 2 and 120 then
    return jsonb_build_object('success',false,'code','invalid_account_name');
  end if;
  if char_length(btrim(coalesce(p_account_number,''))) not between 3 and 80 then
    return jsonb_build_object('success',false,'code','invalid_account_number');
  end if;
  if p_client_request_id is null then
    return jsonb_build_object('success',false,'code','request_id_required');
  end if;
  -- Share the wallet row lock used by the withdrawal insert guard.
  perform 1 from public.wallet_accounts
  where user_id=v_user_id and account_status='active' for update;
  if not found then
    return jsonb_build_object('success',false,'code','wallet_not_active');
  end if;

  v_pin_result:=private.verify_wallet_withdrawal_pin(p_pin);
  if v_pin_result<>'ok' then
    return jsonb_build_object('success',false,'code',v_pin_result);
  end if;

  select * into v_existing from public.wallet_withdrawal_requests where user_id=v_user_id and client_request_id=p_client_request_id;
  if found then
    if v_existing.requested_amount_kes<>p_amount_kes or v_existing.settlement_method<>p_settlement_method
       or v_existing.account_name<>btrim(p_account_name) or v_existing.account_number<>btrim(p_account_number) then
      return jsonb_build_object('success',false,'code','request_details_changed');
    end if;
    return jsonb_build_object('success',true,'code','already_submitted','request_id',v_existing.id);
  end if;
  select phone into v_phone from public.customer_profiles where user_id=v_user_id;
  if nullif(btrim(coalesce(v_phone,'')),'') is null then
    return jsonb_build_object('success',false,'code','profile_phone_required');
  end if;

  select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0)
  into v_balance
  from public.wallet_ledger_entries
  where user_id=v_user_id
    and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
  select coalesce(sum(requested_amount_kes),0)
  into v_reserved from public.wallet_withdrawal_requests
  where user_id=v_user_id and request_status='pending_call';

  if p_amount_kes>greatest(0,v_balance-v_reserved) then
    return jsonb_build_object('success',false,'code','insufficient_withdrawable_balance');
  end if;

  insert into public.wallet_withdrawal_requests(
    user_id,requested_amount_kes,settlement_method,account_name,
    account_number,customer_phone_snapshot,client_request_id
  ) values(
    v_user_id,round(p_amount_kes,2),p_settlement_method,btrim(p_account_name),
    btrim(p_account_number),v_phone,p_client_request_id
  )
  returning id into v_request_id;

  return jsonb_build_object('success',true,'code','submitted','request_id',v_request_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_mark_wallet_withdrawal_contacted(p_withdrawal_id uuid,p_staff_user_id uuid,p_notes text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $function$
declare
  v_row public.wallet_withdrawal_requests%rowtype;
  v_reference text;
  v_phone text;
begin
  if p_staff_user_id is null or p_staff_user_id is distinct from auth.uid()
    or not private.is_leogo_admin('approvals.manage') then raise exception 'Authorized verification required'; end if;
  select * into v_row from public.wallet_withdrawal_requests where id=p_withdrawal_id for update;
  if not found or v_row.request_status<>'pending_call' then raise exception 'Pending withdrawal request not found'; end if;
  v_reference:=(regexp_match(coalesce(p_notes,''),'^Callback verification reference:[[:blank:]]*([^\r\n]{6,120})[[:blank:]]*$','im'))[1];
  v_phone:=(regexp_match(coalesce(p_notes,''),'^Confirmed contact phone:[[:blank:]]*([+0-9 ()-]{7,25})[[:blank:]]*$','im'))[1];
  if v_reference is null or v_phone is null or
    coalesce(p_notes,'') !~* '(^|\n)Independent customer identity verified:[[:blank:]]*yes([[:blank:]]|\r)*($|\n)' or
    coalesce(p_notes,'') !~* '(^|\n)Payout account owner verified:[[:blank:]]*yes([[:blank:]]|\r)*($|\n)' then
    raise exception 'Record independent customer identity, verified callback phone, payout ownership and verification reference';
  end if;
  if private.wallet_normalize_contact_phone(v_phone) is null or
     private.wallet_normalize_contact_phone(v_phone) is distinct from private.wallet_normalize_contact_phone(v_row.customer_phone_snapshot) then
    raise exception 'Verified callback phone must match the submitted request; reject and ask customer to correct it if different';
  end if;
  insert into private.wallet_withdrawal_verifications(withdrawal_id,verified_by,verification_reference,verified_phone,verified_at)
    values(v_row.id,p_staff_user_id,btrim(v_reference),private.wallet_normalize_contact_phone(v_phone),now())
    on conflict(withdrawal_id) do update set verified_by=excluded.verified_by,verification_reference=excluded.verification_reference,
      verified_phone=excluded.verified_phone,verified_at=excluded.verified_at;
  update public.wallet_withdrawal_requests set contacted_at=now(),contacted_by=p_staff_user_id,
    admin_notes='Customer identity, callback and payout ownership independently verified.' where id=v_row.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_approve_wallet_withdrawal(p_withdrawal_id uuid, p_staff_user_id uuid, p_notes text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_request public.wallet_withdrawal_requests%rowtype;
  v_balance numeric(14,2);
  v_other_reserved numeric(14,2);
begin
  if p_staff_user_id is null or p_staff_user_id is distinct from auth.uid() or not private.is_leogo_admin('approvals.manage') then raise exception 'Authorized approval required'; end if;
  select * into v_request from public.wallet_withdrawal_requests
  where id=p_withdrawal_id for update;
  if not found or v_request.request_status<>'pending_call' then
    raise exception 'Pending withdrawal request not found';
  end if;
  if v_request.contacted_at is null or not exists (
      select 1 from private.wallet_withdrawal_verifications v where v.withdrawal_id=v_request.id
        and v.verified_phone=private.wallet_normalize_contact_phone(v_request.customer_phone_snapshot)
    ) then
    raise exception 'Customer phone confirmation is required before approval';
  end if;
  -- Serialize cash movement with account-level reservation checks.
  perform 1 from public.wallet_accounts
  where user_id=v_request.user_id and account_status='active' for update;
  if not found then raise exception 'Wallet must be active'; end if;
  select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0)
  into v_balance from public.wallet_ledger_entries
  where user_id=v_request.user_id and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
  select coalesce(sum(requested_amount_kes),0) into v_other_reserved
  from public.wallet_withdrawal_requests
  where user_id=v_request.user_id and request_status='pending_call' and id<>v_request.id;
  if v_balance-coalesce(v_other_reserved,0) < v_request.requested_amount_kes then
    raise exception 'Wallet balance is no longer sufficient';
  end if;
  insert into public.wallet_ledger_entries(
    user_id,entry_type,direction,amount_kes,withdrawal_request_id,
    external_reference,description
  ) values(
    v_request.user_id,'withdrawal','debit',v_request.requested_amount_kes,
    v_request.id,'WDR-'||upper(substr(replace(v_request.id::text,'-',''),1,10)),
    'Approved wallet withdrawal'
  );
  update public.wallet_withdrawal_requests
  set request_status='approved_processing',approved_at=now(),
      approved_by=p_staff_user_id,scheduled_completion_at=now()+interval '24 hours',
      admin_notes=coalesce(nullif(btrim(coalesce(p_notes,'')),''),admin_notes)
  where id=v_request.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.review_wallet_deposit(p_request_id uuid, p_approve boolean, p_admin_notes text DEFAULT NULL::text, p_reviewed_by uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_request public.wallet_deposit_requests%rowtype;
  v_reference text;
  v_amount text;
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Wallet deposit review permission required'; end if;
  select * into v_request
    from public.wallet_deposit_requests
   where id = p_request_id
   for update;
  if not found then raise exception 'Wallet deposit request not found'; end if;
  if v_request.request_status <> 'pending' then
    if p_approve and v_request.request_status = 'confirmed' then return v_request.id; end if;
    raise exception 'This wallet deposit request has already been reviewed';
  end if;
  if p_approve then
    v_reference:=upper((regexp_match(coalesce(p_admin_notes,''),'^Payment notification reference:[[:blank:]]*([A-Za-z0-9][A-Za-z0-9/-]{5,40})[[:blank:]]*$','im'))[1]);
    v_amount:=(regexp_match(coalesce(p_admin_notes,''),'^Verified received amount \(KSh\):[[:blank:]]*([0-9]{1,9}(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1];
    if v_reference is null or v_amount is null or coalesce(p_admin_notes,'') !~* '(^|\n)Payment recipient verified:[[:blank:]]*yes([[:blank:]]|\r)*($|\n)' then
      raise exception 'Wallet deposits require the official transaction reference, verified received amount and recipient confirmation';
    end if;
    if v_amount::numeric<>v_request.requested_amount_kes then raise exception 'Verified payment amount must match the requested deposit'; end if;
    if v_reference is distinct from upper(split_part(regexp_replace(btrim(v_request.payment_reference),'[[:space:]]+',' ','g'),' ',1)) then
      raise exception 'Official transaction reference does not match the submitted payment reference';
    end if;
    perform 1 from public.wallet_accounts where user_id=v_request.user_id for update;
    if not found then raise exception 'Wallet account not found'; end if;
    perform private.require_payment_notice('wallet_deposit',p_request_id,p_admin_notes);
  end if;
  update public.wallet_deposit_requests
     set request_status = case when p_approve then 'confirmed' else 'rejected' end,
         reviewed_at = now(),
         reviewed_by = (select auth.uid()),
         admin_notes = nullif(btrim(p_admin_notes),'')
   where id = v_request.id;
  if p_approve then
    insert into public.wallet_ledger_entries(
      user_id, entry_type, direction, amount_kes, deposit_request_id,
      external_reference, description
    ) values (
      v_request.user_id,
      case when v_request.deposit_kind='daily_challenge' then 'challenge_saving' else 'normal_saving' end,
      'credit', v_request.requested_amount_kes, v_request.id,
      v_request.payment_reference,
      case when v_request.deposit_kind='daily_challenge'
        then 'Confirmed daily saving for ' || v_request.challenge_date::text
        else 'Confirmed normal saving'
      end
    ) on conflict (deposit_request_id) do nothing;
  end if;
  return v_request.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_complete_wallet_withdrawal(p_withdrawal_id uuid, p_settlement_reference text, p_transfer_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row public.wallet_withdrawal_requests%rowtype;
  v_reference text := upper(btrim(coalesce(p_settlement_reference,'')));
  v_before jsonb;
begin
  if not private.is_leogo_admin('approvals.manage') then
    raise exception 'Authorized Admin withdrawal settlement permission required';
  end if;
  if p_transfer_confirmed is not true then
    raise exception 'Confirm the external payout was actually completed';
  end if;
  if length(v_reference)<6 or length(v_reference)>120 then
    raise exception 'Enter the actual payout transaction reference (6–120 characters)';
  end if;
  select * into v_row from public.wallet_withdrawal_requests
  where id=p_withdrawal_id for update;
  if not found or v_row.request_status<>'approved_processing' then
    raise exception 'Only approved withdrawals awaiting settlement can be completed';
  end if;
  if v_row.approved_at is null or v_row.approved_by is null then
    raise exception 'Admin approval is required before payout confirmation';
  end if;
  if not exists(select 1 from public.wallet_ledger_entries l where l.withdrawal_request_id=v_row.id
     and l.user_id=v_row.user_id and l.entry_type='withdrawal' and l.direction='debit' and l.amount_kes=v_row.requested_amount_kes) then
    raise exception 'Approved withdrawal ledger debit is missing; reconcile before confirming';
  end if;
  v_before:=to_jsonb(v_row);
  update public.wallet_withdrawal_requests
  set request_status='completed',completed_at=now(),
      settlement_reference=v_reference
  where id=v_row.id;
  perform private.write_admin_audit(
    'wallet.withdrawal.payout_confirmed','wallet_withdrawal',v_row.id::text,
    v_before,
    (select to_jsonb(w) from public.wallet_withdrawal_requests w where w.id=v_row.id),
    jsonb_build_object('settlement_reference',v_reference)
  );
  return jsonb_build_object('success',true,'status','completed','withdrawal_id',v_row.id);
end;
$function$;

-- Durable, owner-scoped charged statement snapshots and quote-bound authorization.
create table if not exists private.wallet_statement_snapshot_entries(
 download_id uuid not null references public.wallet_statement_downloads(id) on delete restrict,
 ledger_entry_id uuid not null references public.wallet_ledger_entries(id) on delete restrict,
 primary key(download_id,ledger_entry_id)
);
alter table private.wallet_statement_snapshot_entries enable row level security;
revoke all on private.wallet_statement_snapshot_entries from public,anon,authenticated;

create or replace function private.charge_wallet_statement_download_v2(
 p_statement_format text,p_consent_confirmed boolean,p_client_request_id uuid,
 p_statement_from date,p_statement_to date,p_expected_user_id uuid,p_expected_count integer,p_expected_fee numeric
) returns jsonb language plpgsql security definer set search_path to '' as $$
declare
 v_user uuid:=auth.uid(); v_existing public.wallet_statement_downloads%rowtype;
 v_download public.wallet_statement_downloads%rowtype; v_ledger public.wallet_ledger_entries%rowtype;
 v_ids uuid[]; v_count integer; v_tiers integer; v_fee numeric(14,2); v_rate numeric(14,2);
 v_cash numeric(14,2); v_reserved numeric(14,2); v_active boolean; v_today date:=(now() at time zone 'Africa/Nairobi')::date;
begin
 if v_user is null or v_user is distinct from p_expected_user_id then return jsonb_build_object('success',false,'code','authentication_required'); end if;
 if p_statement_format is null or p_statement_format not in ('excel','pdf') then return jsonb_build_object('success',false,'code','invalid_format'); end if;
 if p_consent_confirmed is not true then return jsonb_build_object('success',false,'code','consent_required'); end if;
 if p_client_request_id is null then return jsonb_build_object('success',false,'code','request_id_required'); end if;
 if p_statement_from is not null and p_statement_to is not null and p_statement_from>p_statement_to then return jsonb_build_object('success',false,'code','invalid_statement_period'); end if;
 -- All charged operations serialize on the account. A previously paid snapshot remains retrievable even when cash is now depleted.
 select account_status='active' into v_active from public.wallet_accounts where user_id=v_user for update;
 if not found then return jsonb_build_object('success',false,'code','wallet_not_active'); end if;
 select * into v_existing from public.wallet_statement_downloads where user_id=v_user and client_request_id=p_client_request_id;
 if found then
   if v_existing.statement_format is distinct from p_statement_format or v_existing.statement_from is distinct from p_statement_from or v_existing.statement_to is distinct from p_statement_to then
     return jsonb_build_object('success',false,'code','request_details_changed');
   end if;
   if not exists(select 1 from private.wallet_statement_snapshot_entries where download_id=v_existing.id) then
     return jsonb_build_object('success',false,'code','legacy_statement');
   end if;
   return jsonb_build_object('success',true,'code','already_charged','download_id',v_existing.id,'transaction_count',v_existing.transaction_count,'fee_amount_kes',v_existing.fee_amount_kes);
 end if;
 if v_active is not true then return jsonb_build_object('success',false,'code','wallet_not_active'); end if;
 -- Capture the exact visible ledger membership including opening entries, not a moving date/offset query.
 select coalesce(array_agg(id order by created_at,id),'{}'::uuid[]),
        count(*) filter(where entry_type<>'statement_download_fee' and (p_statement_from is null or (created_at at time zone 'Africa/Nairobi')::date>=p_statement_from))::integer
 into v_ids,v_count
 from public.wallet_ledger_entries where user_id=v_user
   and (p_statement_to is null or (created_at at time zone 'Africa/Nairobi')::date<=p_statement_to);
 if v_count=0 then return jsonb_build_object('success',false,'code','no_transactions'); end if;
 select statement_fee_per_200_kes into v_rate from public.wallet_settings where id=1;
 v_tiers:=ceil(v_count::numeric/200)::integer; v_fee:=round(v_tiers*v_rate,2);
 if v_count is distinct from p_expected_count or v_fee is distinct from p_expected_fee then
   return jsonb_build_object('success',false,'code','statement_quote_changed','transaction_count',v_count,'fee_amount_kes',v_fee);
 end if;
 select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0) into v_cash
 from public.wallet_ledger_entries where user_id=v_user and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
 select coalesce(sum(requested_amount_kes),0) into v_reserved from public.wallet_withdrawal_requests where user_id=v_user and request_status='pending_call';
 if v_cash-v_reserved<v_fee then return jsonb_build_object('success',false,'code','insufficient_statement_balance'); end if;
 insert into public.wallet_statement_downloads(user_id,statement_format,transaction_count,charged_tiers,fee_amount_kes,client_request_id,statement_from,statement_to)
 values(v_user,p_statement_format,v_count,v_tiers,v_fee,p_client_request_id,p_statement_from,p_statement_to) returning * into v_download;
 if v_fee>0 then
   insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,statement_download_id,external_reference,description)
   values(v_user,'statement_download_fee','debit',v_fee,v_download.id,'STMT-'||upper(p_statement_format)||'-'||left(v_download.id::text,8),upper(p_statement_format)||' wallet statement download fee')
   returning * into v_ledger;
   if p_statement_to is null or v_today<=p_statement_to then v_ids:=array_append(v_ids,v_ledger.id); end if;
 end if;
 insert into private.wallet_statement_snapshot_entries(download_id,ledger_entry_id)
 select v_download.id,unnest(v_ids);
 return jsonb_build_object('success',true,'code','charged','download_id',v_download.id,'transaction_count',v_count,'fee_amount_kes',v_fee);
end $$;

create or replace function public.charge_wallet_statement_download_v2(
 p_statement_format text,p_consent_confirmed boolean,p_client_request_id uuid,
 p_statement_from date,p_statement_to date,p_expected_user_id uuid,p_expected_count integer,p_expected_fee numeric
) returns jsonb language sql set search_path to '' as $$
 select private.charge_wallet_statement_download_v2(p_statement_format,p_consent_confirmed,p_client_request_id,p_statement_from,p_statement_to,p_expected_user_id,p_expected_count,p_expected_fee)
$$;
revoke all on function private.charge_wallet_statement_download_v2(text,boolean,uuid,date,date,uuid,integer,numeric) from public,anon,authenticated;
revoke all on function public.charge_wallet_statement_download_v2(text,boolean,uuid,date,date,uuid,integer,numeric) from public,anon,authenticated;
grant execute on function private.charge_wallet_statement_download_v2(text,boolean,uuid,date,date,uuid,integer,numeric) to authenticated;
grant execute on function public.charge_wallet_statement_download_v2(text,boolean,uuid,date,date,uuid,integer,numeric) to authenticated;

create or replace function public.get_wallet_statement_snapshot_page(p_download_id uuid,p_offset integer default 0,p_limit integer default 500)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_user uuid:=auth.uid();v_rows jsonb;
begin
 if v_user is null or not exists(select 1 from public.wallet_statement_downloads d where d.id=p_download_id and d.user_id=v_user) then
   return jsonb_build_object('success',false,'code','statement_not_found');
 end if;
 if p_offset is null or p_offset<0 or p_limit is null or p_limit not between 1 and 1000 then
   return jsonb_build_object('success',false,'code','invalid_page');
 end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at,x.id),'[]'::jsonb) into v_rows from (
 select l.id,l.created_at,l.entry_type,l.direction,l.amount_kes,l.description,l.external_reference,l.reward_id,r.credit_source
 from private.wallet_statement_snapshot_entries e join public.wallet_ledger_entries l on l.id=e.ledger_entry_id and l.user_id=v_user
 left join public.wallet_shopping_rewards r on r.id=l.reward_id and r.user_id=v_user
 where e.download_id=p_download_id order by l.created_at,l.id limit p_limit offset p_offset
 ) x;
 return jsonb_build_object('success',true,'records',v_rows);
end $$;
revoke all on function public.get_wallet_statement_snapshot_page(uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.get_wallet_statement_snapshot_page(uuid,integer,integer) to authenticated;

-- Old cached clients cannot silently authorize a changed quote or debit again.
create or replace function private.charge_wallet_statement_download(p_statement_format text,p_consent_confirmed boolean,p_client_request_id uuid,p_statement_from date,p_statement_to date)
returns jsonb language sql security definer set search_path to '' as $$
 select jsonb_build_object('success',false,'code','refresh_required')
$$;

create or replace function public.admin_wallet_ledger_report(p_from date,p_to date,p_status text default null,p_search text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_rows jsonb;
begin
 if not private.is_leogo_admin('reports.export') then raise exception 'Reports permission required'; end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>3660 then raise exception 'Choose a valid reporting period'; end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.date desc,x.id),'[]'::jsonb) into v_rows from (
 select l.id,l.created_at as date,coalesce(c.full_name,'Wallet customer') customer,l.entry_type status,l.direction,l.description,
 l.external_reference reference,
 case when l.entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore') and l.direction='credit' then l.amount_kes else 0 end cash_credit_kes,
 case when l.entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore') and l.direction='debit' then l.amount_kes else 0 end cash_debit_kes,
 case when l.entry_type in ('shopping_reward','reward_redemption','reward_redemption_restore') then (case when l.direction='credit' then l.amount_kes else -l.amount_kes end) else 0 end rewards_points
 from public.wallet_ledger_entries l left join public.customer_profiles c on c.user_id=l.user_id
 where l.created_at>=p_from::timestamp at time zone 'Africa/Nairobi' and l.created_at<(p_to+1)::timestamp at time zone 'Africa/Nairobi'
 and (nullif(btrim(p_status),'') is null or l.entry_type=p_status)
 and (nullif(btrim(p_search),'') is null or concat_ws(' ',c.full_name,l.external_reference,l.entry_type,l.description) ilike '%'||btrim(p_search)||'%')
 ) x;
 return jsonb_build_object('report_code','wallet_ledger','generated_at',now(),'record_count',jsonb_array_length(v_rows),'records',v_rows);
end $$;
revoke all on function public.admin_wallet_ledger_report(date,date,text,text) from public,anon,authenticated;
grant execute on function public.admin_wallet_ledger_report(date,date,text,text) to authenticated;

-- Server-side challenge history: never let a rejected older attempt overwrite a covered date.
create or replace function public.get_my_wallet_challenge_progress()
returns jsonb language plpgsql set search_path to '' as $$
declare v_user uuid:=auth.uid();v_today date:=(now() at time zone 'Africa/Nairobi')::date;v_history jsonb;v_streak integer;
begin
 if v_user is null then return jsonb_build_object('success',false,'code','authentication_required'); end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into v_history from (
 select c.id,c.daily_amount_kes,c.start_date,c.end_date,c.period_days,c.challenge_status,c.created_at,
 (select count(*) from public.wallet_deposit_requests d where d.user_id=v_user and d.challenge_id=c.id and d.request_status='confirmed') as covered,
 (select count(*) from public.wallet_deposit_requests d where d.user_id=v_user and d.challenge_id=c.id and d.request_status='pending') as pending,
 (select coalesce(jsonb_agg(jsonb_build_object('challenge_date',d.challenge_date,'request_status',d.request_status)),'[]'::jsonb)
  from public.wallet_deposit_requests d where d.user_id=v_user and d.challenge_id=c.id and d.request_status in ('pending','confirmed')) as days
 from public.wallet_challenges c where c.user_id=v_user order by c.created_at desc limit 10
 ) x;
 with recursive confirmed as (
 select distinct challenge_date as day from public.wallet_deposit_requests where user_id=v_user and deposit_kind='daily_challenge' and request_status='confirmed'
 ), streak(day) as (
 select day from confirmed where day=case when exists(select 1 from confirmed where day=v_today) then v_today else v_today-1 end
 union all select c.day from streak s join confirmed c on c.day=s.day-1
 ) select count(*)::integer into v_streak from streak;
 return jsonb_build_object('success',true,'challenges',v_history,'streak',coalesce(v_streak,0));
end $$;
revoke all on function public.get_my_wallet_challenge_progress() from public,anon,authenticated;
grant execute on function public.get_my_wallet_challenge_progress() to authenticated;
