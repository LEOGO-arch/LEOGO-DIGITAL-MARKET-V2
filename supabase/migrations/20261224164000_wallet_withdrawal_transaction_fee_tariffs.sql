
-- Optional withdrawal tariff. Existing withdrawals stay zero-fee; Admin explicitly enables rates.
create table if not exists private.wallet_withdrawal_tariff(
 id integer primary key check(id=1), enabled boolean not null default false,
 bands jsonb not null default '[]'::jsonb, revision uuid not null default gen_random_uuid()
);
alter table private.wallet_withdrawal_tariff enable row level security;
revoke all on private.wallet_withdrawal_tariff from public,anon,authenticated,service_role;
insert into private.wallet_withdrawal_tariff(id) values(1) on conflict do nothing;
alter table public.wallet_withdrawal_requests add column if not exists withdrawal_fee_kes numeric(14,2) not null default 0 check(withdrawal_fee_kes>=0);
alter table private.wallet_withdrawal_otp add column if not exists withdrawal_fee_kes numeric(14,2) not null default 0 check(withdrawal_fee_kes>=0);
alter table public.wallet_ledger_entries drop constraint wallet_ledger_entries_entry_type_check;
alter table public.wallet_ledger_entries add constraint wallet_ledger_entries_entry_type_check check(entry_type in ('normal_saving','challenge_saving','purchase','refund','withdrawal','withdrawal_fee','loan_disbursement','loan_repayment','admin_adjustment','shopping_reward','reward_redemption','reward_redemption_restore','maintenance_fee','statement_download_fee'));
alter table public.wallet_ledger_entries add constraint wallet_withdrawal_fee_ledger_check check(entry_type<>'withdrawal_fee' or (direction='debit' and withdrawal_request_id is not null));
drop index public.wallet_ledger_entries_withdrawal_request_uidx;
create unique index wallet_ledger_entries_withdrawal_request_uidx on public.wallet_ledger_entries(withdrawal_request_id) where withdrawal_request_id is not null and entry_type<>'withdrawal_fee';
create unique index wallet_ledger_entries_withdrawal_fee_uidx on public.wallet_ledger_entries(withdrawal_request_id) where withdrawal_request_id is not null and entry_type='withdrawal_fee';

create function public.admin_get_wallet_withdrawal_tariff() returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.wallet_withdrawal_tariff%rowtype;
begin
 if not private.is_leogo_admin('fees.manage') then raise exception 'Fee settings permission required'; end if;
 select * into r from private.wallet_withdrawal_tariff where id=1;
 if not found then raise exception 'Withdrawal fee settings unavailable';end if;
 return to_jsonb(r);
end $$;
revoke all on function public.admin_get_wallet_withdrawal_tariff() from public,anon,service_role;
grant execute on function public.admin_get_wallet_withdrawal_tariff() to authenticated;
create function public.admin_save_wallet_withdrawal_tariff(p_enabled boolean,p_bands jsonb,p_revision uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare r private.wallet_withdrawal_tariff%rowtype; v jsonb; lo numeric; hi numeric; charge numeric; previous_ceiling numeric; normalized jsonb:='[]';
begin
 if not private.is_leogo_admin('fees.manage') then raise exception 'Fee settings permission required'; end if;
 if p_enabled is null or p_bands is null or jsonb_typeof(p_bands)<>'array' then raise exception 'Invalid withdrawal tariff';end if;
 if jsonb_array_length(p_bands)>100 or (p_enabled and jsonb_array_length(p_bands)=0) then raise exception 'Configure between 1 and 100 transaction bands before enabling charges';end if;
 for v in select value from jsonb_array_elements(p_bands) loop
  if jsonb_typeof(v) is distinct from 'object' or jsonb_typeof(v->'min') is distinct from 'number' or jsonb_typeof(v->'max') is distinct from 'number' or jsonb_typeof(v->'fee') is distinct from 'number' then raise exception 'Each band requires numeric minimum, maximum and fee';end if;
  lo:=(v->>'min')::numeric;hi:=(v->>'max')::numeric;charge:=(v->>'fee')::numeric;
  if lo<0.01 or hi<lo or hi>10000000 or charge<0 or charge>lo or lo<>round(lo,2) or hi<>round(hi,2) or charge<>round(charge,2) then raise exception 'Invalid transaction band: minimum must be positive, maximum at least minimum, fee between zero and minimum, with up to two decimal places';end if;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('min',lo,'max',hi,'fee',charge));
 end loop;
 select coalesce(jsonb_agg(value order by (value->>'min')::numeric),'[]'::jsonb) into normalized from jsonb_array_elements(normalized);
 for v in select value from jsonb_array_elements(normalized) loop
  lo:=(v->>'min')::numeric;hi:=(v->>'max')::numeric;
  if previous_ceiling is not null and lo<>previous_ceiling+0.01 then raise exception 'Withdrawal pricing bands must be contiguous without gaps or overlaps (next minimum = preceding maximum + KSh 0.01)';end if;
  previous_ceiling:=hi;
 end loop;
 select * into r from private.wallet_withdrawal_tariff where id=1 for update;
 if not found or r.revision is distinct from p_revision then raise exception 'Withdrawal fee rules changed. Refresh and review before saving';end if;
 update private.wallet_withdrawal_tariff set enabled=p_enabled,bands=normalized,revision=gen_random_uuid() where id=1;
 perform private.write_admin_audit('fees.wallet.withdrawal.updated','wallet_settings','1',to_jsonb(r),(select to_jsonb(t) from private.wallet_withdrawal_tariff t where id=1));
 return (select to_jsonb(t) from private.wallet_withdrawal_tariff t where id=1);
end $$;
revoke all on function public.admin_save_wallet_withdrawal_tariff(boolean,jsonb,uuid) from public,anon,service_role;
grant execute on function public.admin_save_wallet_withdrawal_tariff(boolean,jsonb,uuid) to authenticated;

create function private.wallet_withdrawal_fee_quote(p_amount numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare t private.wallet_withdrawal_tariff%rowtype; f numeric;
begin
 if p_amount is null or p_amount<0.01 or p_amount>10000000 or p_amount<>round(p_amount,2) then return jsonb_build_object('success',false,'code','invalid_amount');end if;
 select * into t from private.wallet_withdrawal_tariff where id=1;
 if not found then return jsonb_build_object('success',false,'code','withdrawal_tariff_unavailable');end if;
 if not t.enabled then f:=0;else
  select (value->>'fee')::numeric into f from jsonb_array_elements(t.bands) where p_amount between (value->>'min')::numeric and (value->>'max')::numeric;
  if not found then return jsonb_build_object('success',false,'code','withdrawal_amount_outside_bands');end if;
 end if;
 return jsonb_build_object('success',true,'amount',p_amount,'fee',f,'total',p_amount+f);
end $$;
revoke all on function private.wallet_withdrawal_fee_quote(numeric) from public,anon,authenticated,service_role;
create function public.get_wallet_withdrawal_fee_quote(p_amount numeric) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then return jsonb_build_object('success',false,'code','authentication_required');end if;
 return private.wallet_withdrawal_fee_quote(p_amount);
end $$;
revoke all on function public.get_wallet_withdrawal_fee_quote(numeric) from public,anon,service_role;
grant execute on function public.get_wallet_withdrawal_fee_quote(numeric) to authenticated;

CREATE OR REPLACE FUNCTION public.get_my_wallet_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_cash_balance numeric(14,2) := 0;
  v_points numeric(14,2) := 0;
  v_reserved numeric(14,2) := 0;
  v_total_saved numeric(14,2) := 0;
  v_transaction_count integer := 0;
  v_statement_fee numeric(14,2) := 0;
begin
  if v_user_id is null then
    return jsonb_build_object('success',false,'code','authentication_required');
  end if;

  select
    coalesce(sum(
      case
        when entry_type in ('shopping_reward','reward_redemption','reward_redemption_restore') then 0
        when direction='credit' then amount_kes
        else -amount_kes
      end
    ),0),
    coalesce(sum(
      case
        when entry_type='shopping_reward' and direction='credit' then amount_kes
        when entry_type='reward_redemption' and direction='debit' then -amount_kes
        when entry_type='reward_redemption_restore' and direction='credit' then amount_kes
        else 0
      end
    ),0),
    coalesce(sum(
      case when direction='credit' and entry_type in ('normal_saving','challenge_saving')
      then amount_kes else 0 end
    ),0),
    count(*) filter(where entry_type<>'statement_download_fee')
  into v_cash_balance,v_points,v_total_saved,v_transaction_count
  from public.wallet_ledger_entries
  where user_id=v_user_id;

  select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0)
  into v_reserved
  from public.wallet_withdrawal_requests
  where user_id=v_user_id and request_status='pending_call';

  select statement_fee_per_200_kes
  into v_statement_fee
  from public.wallet_settings
  where id=1;

  return jsonb_build_object(
    'success',true,
    'balance',greatest(0,v_cash_balance),
    'cash_balance',greatest(0,v_cash_balance),
    'reserved',greatest(0,v_reserved),
    'withdrawable',greatest(0,v_cash_balance-v_reserved),
    'total_saved',greatest(0,v_total_saved),
    'points',greatest(0,v_points),
    'points_value_kes',greatest(0,v_points),
    'shopping_voucher_balance_kes',greatest(0,v_points),
    'shopping_voucher_checkout_max_percent',50,
    'shopping_voucher_rule','Checkout total must be greater than voucher balance; voucher covers up to 50% of eligible checkout.',
    'points_conversion','1 point = KSh 1',
    'statement_transaction_count',v_transaction_count,
    'statement_fee_per_200_kes',v_statement_fee,
    'statement_download_fee',case when v_transaction_count=0 then 0
      else ceil(v_transaction_count::numeric/200)*v_statement_fee end
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_create_marketplace_wallet_order(p_items jsonb, p_receiver_name text, p_contact_number text, p_delivery_zone text, p_county text, p_sub_county text, p_estate text, p_landmark text, p_location_link text, p_pickup_station_id uuid, p_client_request_id uuid, p_use_reward_points boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();
 v_existing public.wallet_checkout_payments%rowtype;
 v_order public.marketplace_orders%rowtype;
 v_result jsonb;
 v_order_id uuid;
 v_amount numeric(14,2);
 v_cash numeric(14,2);
 v_reserved numeric(14,2);
 v_ledger_id uuid;
 v_payment_id uuid;
begin
 if v_uid is null then raise exception 'Sign in required'; end if;
 if p_client_request_id is null then raise exception 'Idempotency request ID required'; end if;
 -- Server-side kill switch; no SQL client parameter can bypass it.
 if not exists(
   select 1 from public.wallet_checkout_activation
   where id=1 and enabled and custody_partner_approved and atomic_ledger_verified
     and refund_flow_verified and settlement_reconciliation_verified
 ) then raise exception 'Wallet checkout is not activated by LEOGO'; end if;
 select * into v_existing from public.wallet_checkout_payments
 where user_id=v_uid and client_request_id=p_client_request_id;
 if found then
   return jsonb_build_object('ok',true,'order_id',v_existing.order_id,'wallet_payment_id',v_existing.id,
     'amount_paid_kes',v_existing.amount_kes,'already_processed',true);
 end if;
 -- Existing marketplace function owns validation, price calculation, stock reservation,
 -- delivery fees, seller sub-orders and reward redemption. A failure below rolls it all back.
 v_result:=public.customer_create_marketplace_order_v2(
   p_items,p_receiver_name,p_contact_number,p_delivery_zone,p_county,p_sub_county,
   p_estate,p_landmark,p_location_link,p_pickup_station_id,'till',
   'WALLET PENDING '||p_client_request_id::text,p_use_reward_points);
 v_order_id:=(v_result->>'order_id')::uuid;
 select * into v_order from public.marketplace_orders where id=v_order_id for update;
 if not found or v_order.customer_id<>v_uid then raise exception 'Order ownership could not be confirmed'; end if;
 if v_order.order_status<>'placed' or v_order.payment_status<>'submitted' then
   raise exception 'Order is not eligible for wallet payment';
 end if;
 v_amount:=coalesce(v_order.external_amount_due_kes,
     v_order.grand_total_kes-coalesce(v_order.reward_points_redeemed_kes,0));
 if v_amount<=0 then raise exception 'No wallet cash payment is due for this order'; end if;
 -- Same lock as the withdrawal request function, serializing spending and reservations.
 perform 1 from public.wallet_accounts where user_id=v_uid and account_status='active' for update;
 if not found then raise exception 'Active Savings Wallet required'; end if;
 select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0)
 into v_cash from public.wallet_ledger_entries
 where user_id=v_uid and entry_type not in
 ('shopping_reward','reward_redemption','reward_redemption_restore');
 select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0) into v_reserved
 from public.wallet_withdrawal_requests where user_id=v_uid and request_status='pending_call';
 if v_amount>greatest(0,v_cash-v_reserved) then raise exception 'Insufficient available wallet savings'; end if;
 -- The ledger and order change commit in this same function transaction.
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,external_reference,description)
 values(v_uid,'purchase','debit',v_amount,'wallet-order:'||v_order_id::text,
   'Marketplace purchase '||left(v_order.order_reference,100))
 returning id into v_ledger_id;
 insert into public.wallet_checkout_payments(order_id,user_id,client_request_id,amount_kes,purchase_ledger_entry_id)
 values(v_order_id,v_uid,p_client_request_id,v_amount,v_ledger_id) returning id into v_payment_id;
 update public.marketplace_orders set payment_method='wallet',payment_status='verified_paid',
   payment_verified_at=now(),payment_verified_by=null,external_amount_due_kes=0,
   payment_message='Wallet ledger payment '||v_payment_id::text,updated_at=now()
 where id=v_order_id;
 return jsonb_build_object('ok',true,'order_id',v_order_id,'wallet_payment_id',v_payment_id,
   'amount_paid_kes',v_amount,'already_processed',false);
end $function$;

CREATE OR REPLACE FUNCTION public.apply_monthly_wallet_maintenance_fees()
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_settings public.wallet_settings%rowtype;
  v_period date := date_trunc('month',(now() at time zone 'Africa/Nairobi'))::date;
  v_count integer := 0;
  v_row record;
  v_current_cash numeric(14,2);
  v_current_reserved numeric(14,2);
begin
  select * into v_settings from public.wallet_settings where id=1;
  if v_settings.maintenance_fee_kes<=0
    or v_period<v_settings.maintenance_fee_effective_from then
    return 0;
  end if;

  for v_row in
    select a.user_id,
      coalesce(sum(case when l.direction='credit' then l.amount_kes else -l.amount_kes end),0) as balance,
      coalesce((
        select sum(w.requested_amount_kes+w.withdrawal_fee_kes)
        from public.wallet_withdrawal_requests w
        where w.user_id=a.user_id and w.request_status='pending_call'
      ),0) as reserved
    from public.wallet_accounts a
    left join public.wallet_ledger_entries l on l.user_id=a.user_id
      and l.entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore')
    where a.account_status='active'
      and not exists(
        select 1 from public.wallet_ledger_entries x
        where x.user_id=a.user_id and x.entry_type='maintenance_fee'
          and x.maintenance_period=v_period
      )
    group by a.user_id
  loop
    -- A recent cash payment or withdrawal may have changed the precomputed
    -- totals. Recheck under the same account lock used for withdrawals.
    perform 1 from public.wallet_accounts where user_id=v_row.user_id and account_status='active' for update;
    if not found then continue; end if;
    select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0)
    into v_current_cash from public.wallet_ledger_entries
    where user_id=v_row.user_id and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
    select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0)
    into v_current_reserved from public.wallet_withdrawal_requests
    where user_id=v_row.user_id and request_status='pending_call';
    if v_current_cash-v_current_reserved>=v_settings.maintenance_fee_kes then
      insert into public.wallet_ledger_entries(
        user_id,entry_type,direction,amount_kes,maintenance_period,
        external_reference,description
      ) values(
        v_row.user_id,'maintenance_fee','debit',v_settings.maintenance_fee_kes,
        v_period,'MAINT-'||to_char(v_period,'YYYY-MM'),
        'LEOGO Wallet monthly maintenance fee'
      ) on conflict do nothing;
      if found then v_count:=v_count+1; end if;
    end if;
  end loop;
  return v_count;
end;
$function$;

CREATE OR REPLACE FUNCTION private.charge_wallet_statement_download_v2(p_statement_format text, p_consent_confirmed boolean, p_client_request_id uuid, p_statement_from date, p_statement_to date, p_expected_user_id uuid, p_expected_count integer, p_expected_fee numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if v_rate is null or v_rate<0 then return jsonb_build_object('success',false,'code','wallet_settings_unavailable'); end if;
 v_tiers:=ceil(v_count::numeric/200)::integer; v_fee:=round(v_tiers*v_rate,2);
 if v_count is distinct from p_expected_count or v_fee is distinct from p_expected_fee then
   return jsonb_build_object('success',false,'code','statement_quote_changed','transaction_count',v_count,'fee_amount_kes',v_fee);
 end if;
 select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0) into v_cash
 from public.wallet_ledger_entries where user_id=v_user and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
 select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0) into v_reserved from public.wallet_withdrawal_requests where user_id=v_user and request_status='pending_call';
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
end $function$;

CREATE OR REPLACE FUNCTION public.enforce_wallet_withdrawal_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_balance numeric(14,2);
  v_reserved numeric(14,2);
begin
  if v_user_id is null or new.user_id <> v_user_id then
    raise exception 'Authentication required';
  end if;
  if new.request_status <> 'pending_call'
    or new.contacted_at is not null or new.contacted_by is not null
    or new.admin_notes is not null or new.approved_at is not null
    or new.approved_by is not null or new.scheduled_completion_at is not null
    or new.completed_at is not null or new.settlement_reference is not null then
    raise exception 'Invalid withdrawal request state';
  end if;
  if not exists (
    select 1 from public.wallet_accounts
    where user_id=v_user_id and account_status='active'
  ) then
    raise exception 'Your wallet account is not active';
  end if;
  -- Prevent concurrent withdrawal insertions from using the same free cash.
  perform 1 from public.wallet_accounts
  where user_id=v_user_id and account_status='active' for update;
  if not found then raise exception 'Wallet account is not active'; end if;
  select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0)
  into v_balance from public.wallet_ledger_entries
  where user_id=v_user_id and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
  select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0)
  into v_reserved from public.wallet_withdrawal_requests
  where user_id=v_user_id and request_status='pending_call';
  if new.requested_amount_kes+new.withdrawal_fee_kes > greatest(0,v_balance-v_reserved) then
    raise exception 'Withdrawal amount exceeds your available withdrawable balance';
  end if;
  return new;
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
  select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0) into v_other_reserved
  from public.wallet_withdrawal_requests
  where user_id=v_request.user_id and request_status='pending_call' and id<>v_request.id;
  if v_balance-coalesce(v_other_reserved,0) < v_request.requested_amount_kes+v_request.withdrawal_fee_kes then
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
  if v_request.withdrawal_fee_kes>0 then
    insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,withdrawal_request_id,external_reference,description)
    values(v_request.user_id,'withdrawal_fee','debit',v_request.withdrawal_fee_kes,v_request.id,'WDR-FEE-'||upper(substr(replace(v_request.id::text,'-',''),1,10)),'Wallet withdrawal transaction charge');
  end if;
  update public.wallet_withdrawal_requests
  set request_status='approved_processing',approved_at=now(),
      approved_by=p_staff_user_id,scheduled_completion_at=now()+interval '24 hours',
      admin_notes=coalesce(nullif(btrim(coalesce(p_notes,'')),''),admin_notes)
  where id=v_request.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.wallet_issue_withdrawal_otp(p_user uuid, p_session uuid, p_amount numeric, p_method text, p_name text, p_number text, p_request uuid, p_pin text, p_expected_fee numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_otp private.wallet_withdrawal_otp%rowtype; v_phone text; v_pin_result text; v_balance numeric; v_reserved numeric;
 v_hash text; v_code text; v_bytes bytea; v_n integer; v_id uuid:=gen_random_uuid();
 v_old public.wallet_withdrawal_requests%rowtype; v_sub text; v_quote jsonb; v_fee numeric;
begin
 if p_user is null or p_session is null or p_request is null or not exists(select 1 from auth.sessions where id=p_session and user_id=p_user and (not_after is null or not_after>now())) then
  return jsonb_build_object('success',false,'code','authentication_required');
 end if;
 if p_amount is null or p_amount<=0 or p_amount>10000000 or p_amount<>round(p_amount,2) then return jsonb_build_object('success',false,'code','invalid_amount'); end if;
 if p_method is null or p_method not in ('mpesa','bank','sacco','other') then return jsonb_build_object('success',false,'code','invalid_settlement_method'); end if;
 if char_length(btrim(coalesce(p_name,''))) not between 2 and 120 then return jsonb_build_object('success',false,'code','invalid_account_name'); end if;
 if char_length(btrim(coalesce(p_number,''))) not between 3 and 80 then return jsonb_build_object('success',false,'code','invalid_account_number'); end if;
 perform 1 from public.wallet_accounts where user_id=p_user and account_status='active' for update;
 if not found then return jsonb_build_object('success',false,'code','wallet_not_active'); end if;
 select * into v_otp from private.wallet_withdrawal_otp where user_id=p_user for update;
 if v_otp.locked_until>now() then return jsonb_build_object('success',false,'code','otp_locked'); end if;
 -- Reuse the existing PIN verifier under this trusted service-only call, restore the claim immediately.
 v_sub:=current_setting('request.jwt.claim.sub',true);
 perform set_config('request.jwt.claim.sub',p_user::text,true);
 v_pin_result:=private.verify_wallet_withdrawal_pin(p_pin);
 perform set_config('request.jwt.claim.sub',coalesce(v_sub,''),true);
 if v_pin_result<>'ok' then return jsonb_build_object('success',false,'code',v_pin_result); end if;
 select encode(extensions.digest(withdrawal_pin_hash,'sha256'),'hex') into v_hash from private.wallet_security_credentials where user_id=p_user;
 select * into v_old from public.wallet_withdrawal_requests where user_id=p_user and client_request_id=p_request;
 if found then
  if v_old.requested_amount_kes<>p_amount or v_old.settlement_method<>p_method or v_old.account_name<>btrim(p_name) or v_old.account_number<>btrim(p_number) then return jsonb_build_object('success',false,'code','request_details_changed'); end if;
  return jsonb_build_object('success',true,'code','already_submitted','request_id',v_old.id);
 end if;
 v_quote:=private.wallet_withdrawal_fee_quote(p_amount);
 if v_quote->>'success'<>'true' then return v_quote;end if;
 v_fee:=(v_quote->>'fee')::numeric;
 if p_expected_fee is distinct from v_fee then return jsonb_build_object('success',false,'code','withdrawal_fee_changed','fee',v_fee,'total',p_amount+v_fee);end if;
 v_phone:=private.wallet_verified_withdrawal_phone(p_user);
 if v_phone is null then return jsonb_build_object('success',false,'code','verified_phone_required'); end if;
 if v_otp.issued_at>now()-interval '60 seconds' or (v_otp.window_start>now()-interval '1 hour' and v_otp.send_count>=5) then
  return jsonb_build_object('success',false,'code','otp_rate_limited');
 end if;
 select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0) into v_balance from public.wallet_ledger_entries where user_id=p_user and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
 select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0) into v_reserved from public.wallet_withdrawal_requests where user_id=p_user and request_status='pending_call';
 if p_amount+v_fee>greatest(0,v_balance-v_reserved) then return jsonb_build_object('success',false,'code','insufficient_withdrawable_balance'); end if;
 -- 24-bit rejection sampling avoids modulo bias.
 loop
  v_bytes:=extensions.gen_random_bytes(3);
  v_n:=get_byte(v_bytes,0)*65536+get_byte(v_bytes,1)*256+get_byte(v_bytes,2);
  exit when v_n<16000000;
 end loop;
 v_code:=lpad((v_n%1000000)::text,6,'0');
 insert into private.wallet_withdrawal_otp(user_id,challenge_id,request_id,session_id,phone,amount,method,account_name,account_number,pin_hash,code_hash,expires_at,issued_at,window_start,send_count,failed_attempts,locked_until,withdrawal_fee_kes)
 values(p_user,v_id,p_request,p_session,v_phone,p_amount,p_method,btrim(p_name),btrim(p_number),v_hash,extensions.crypt(v_code,extensions.gen_salt('bf',12)),now()+interval '5 minutes',now(),
 case when v_otp.window_start>now()-interval '1 hour' then v_otp.window_start else now() end,
 case when v_otp.window_start>now()-interval '1 hour' then v_otp.send_count+1 else 1 end,
 case when v_otp.locked_until is not null and v_otp.locked_until<=now() then 0 else coalesce(v_otp.failed_attempts,0) end,null,v_fee)
 on conflict(user_id) do update set challenge_id=excluded.challenge_id,request_id=excluded.request_id,session_id=excluded.session_id,phone=excluded.phone,amount=excluded.amount,method=excluded.method,account_name=excluded.account_name,account_number=excluded.account_number,pin_hash=excluded.pin_hash,code_hash=excluded.code_hash,expires_at=excluded.expires_at,issued_at=excluded.issued_at,delivered_at=null,consumed_at=null,withdrawal_id=null,window_start=excluded.window_start,send_count=excluded.send_count,failed_attempts=excluded.failed_attempts,locked_until=null,withdrawal_fee_kes=excluded.withdrawal_fee_kes;
 return jsonb_build_object('success',true,'code','issued','challenge_id',v_id,'otp',v_code,'phone',v_phone,'amount',p_amount,'fee',v_fee,'total',p_amount+v_fee);
end $function$;

revoke all on function public.wallet_issue_withdrawal_otp(uuid,uuid,numeric,text,text,text,uuid,text,numeric) from public,anon,authenticated;
grant execute on function public.wallet_issue_withdrawal_otp(uuid,uuid,numeric,text,text,text,uuid,text,numeric) to service_role;
-- Older clients cannot bypass explicit fee quotation, even while charges are disabled.
create or replace function public.wallet_issue_withdrawal_otp(p_user uuid,p_session uuid,p_amount numeric,p_method text,p_name text,p_number text,p_request uuid,p_pin text) returns jsonb language sql security definer set search_path='' as $$select jsonb_build_object('success',false,'code','withdrawal_fee_quote_required')$$;
revoke all on function public.wallet_issue_withdrawal_otp(uuid,uuid,numeric,text,text,text,uuid,text) from public,anon,authenticated;
grant execute on function public.wallet_issue_withdrawal_otp(uuid,uuid,numeric,text,text,text,uuid,text) to service_role;

CREATE OR REPLACE FUNCTION private.confirm_wallet_withdrawal_otp(p_challenge uuid, p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_session uuid; v_otp private.wallet_withdrawal_otp%rowtype;
 v_credential private.wallet_security_credentials%rowtype; v_balance numeric; v_reserved numeric; v_id uuid;
begin
 v_session:=nullif(auth.jwt()->>'session_id','')::uuid;
 if v_user is null or v_session is null or not exists(select 1 from auth.sessions where id=v_session and user_id=v_user and (not_after is null or not_after>now())) then return jsonb_build_object('success',false,'code','authentication_required'); end if;
 perform 1 from public.wallet_accounts where user_id=v_user and account_status='active' for update;
 if not found then return jsonb_build_object('success',false,'code','wallet_not_active'); end if;
 select * into v_otp from private.wallet_withdrawal_otp where user_id=v_user and challenge_id=p_challenge and session_id=v_session for update;
 if not found then return jsonb_build_object('success',false,'code','otp_expired'); end if;
 if v_otp.consumed_at is not null then return jsonb_build_object('success',true,'code','already_submitted','request_id',v_otp.withdrawal_id); end if;
 if v_otp.locked_until>now() then return jsonb_build_object('success',false,'code','otp_locked'); end if;
 if v_otp.expires_at<=now() or v_otp.delivered_at is null or v_otp.code_hash is null then return jsonb_build_object('success',false,'code','otp_expired'); end if;
 select * into v_credential from private.wallet_security_credentials where user_id=v_user for update;
 if not found or encode(extensions.digest(v_credential.withdrawal_pin_hash,'sha256'),'hex') is distinct from v_otp.pin_hash or v_credential.locked_until>now() or private.wallet_verified_withdrawal_phone(v_user) is distinct from v_otp.phone then return jsonb_build_object('success',false,'code','otp_expired'); end if;
 if p_code is null or p_code !~ '^[0-9]{6}$' or extensions.crypt(p_code,v_otp.code_hash) is distinct from v_otp.code_hash then
  update private.wallet_withdrawal_otp set failed_attempts=least(5,failed_attempts+1),locked_until=case when failed_attempts>=4 then now()+interval '30 minutes' else null end where user_id=v_user;
  return jsonb_build_object('success',false,'code',case when v_otp.failed_attempts>=4 then 'otp_locked' else 'invalid_otp' end);
 end if;
 select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0) into v_balance from public.wallet_ledger_entries where user_id=v_user and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
 select coalesce(sum(requested_amount_kes+withdrawal_fee_kes),0) into v_reserved from public.wallet_withdrawal_requests where user_id=v_user and request_status='pending_call';
 if v_otp.amount+v_otp.withdrawal_fee_kes>greatest(0,v_balance-v_reserved) then return jsonb_build_object('success',false,'code','insufficient_withdrawable_balance'); end if;
 insert into public.wallet_withdrawal_requests(user_id,requested_amount_kes,settlement_method,account_name,account_number,customer_phone_snapshot,client_request_id,withdrawal_fee_kes)
 values(v_user,v_otp.amount,v_otp.method,v_otp.account_name,v_otp.account_number,v_otp.phone,v_otp.request_id,v_otp.withdrawal_fee_kes) returning id into v_id;
 update private.wallet_withdrawal_otp set consumed_at=now(),withdrawal_id=v_id,code_hash=null,failed_attempts=0,locked_until=null where user_id=v_user;
 return jsonb_build_object('success',true,'code','submitted','request_id',v_id);
end $function$;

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
  if v_row.withdrawal_fee_kes>0 and not exists(select 1 from public.wallet_ledger_entries l where l.withdrawal_request_id=v_row.id and l.user_id=v_row.user_id and l.entry_type='withdrawal_fee' and l.direction='debit' and l.amount_kes=v_row.withdrawal_fee_kes) then raise exception 'Withdrawal charge ledger debit missing; reconcile before confirming';end if;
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
