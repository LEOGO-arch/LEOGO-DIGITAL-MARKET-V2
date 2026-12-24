-- Keep restricted savings writes behind authenticated, owner-checked RPCs in both environments.
create or replace function private.wallet_deposit_reference_code(p_reference text)
returns text language sql immutable set search_path to '' as $$
 select case when code ~ '^[A-Z0-9][A-Z0-9/-]{5,40}$' then code else null end
 from (select upper(split_part(regexp_replace(btrim(coalesce(p_reference,'')),'[[:space:]]+',' ','g'),' ',1)) code) q
$$;
revoke all on function private.wallet_deposit_reference_code(text) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION private.start_wallet_challenge(p_daily_amount_kes bigint, p_start_date date, p_period_days integer)
 RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_challenge_id uuid;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if p_daily_amount_kes is null or p_daily_amount_kes <= 0 or p_daily_amount_kes > 1000000 then
    raise exception 'Enter a valid daily saving amount';
  end if;
  if p_period_days not in (7,30,90) then raise exception 'Select a valid challenge period'; end if;
  if p_start_date is null or p_start_date < v_today or p_start_date > v_today + 30 then
    raise exception 'Challenge start date must be today or within the next 30 days';
  end if;
  perform private.ensure_wallet_account(v_user_id);
  perform 1 from public.wallet_accounts where user_id=v_user_id and account_status='active' for update;
  if not found then raise exception 'Wallet account is not active'; end if;
  update public.wallet_challenges
     set challenge_status = 'completed'
   where user_id = v_user_id
     and challenge_status = 'active'
     and end_date < v_today;
  if exists (
    select 1 from public.wallet_challenges
    where user_id = v_user_id and challenge_status = 'active'
  ) then
    raise exception 'You already have an active saving challenge';
  end if;
  insert into public.wallet_challenges(
    user_id, daily_amount_kes, start_date, period_days, end_date
  ) values (
    v_user_id, p_daily_amount_kes, p_start_date, p_period_days,
    p_start_date + (p_period_days - 1)
  ) returning id into v_challenge_id;
  return v_challenge_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.submit_wallet_deposit(p_amount_kes bigint, p_payment_reference text)
 RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_request_id uuid;
  v_reference text := private.wallet_deposit_reference_code(p_payment_reference);
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if p_amount_kes is null or p_amount_kes <= 0 or p_amount_kes > 1000000 then
    raise exception 'Enter a valid saving amount';
  end if;
  if v_reference is null then
    raise exception 'Enter a valid payment reference';
  end if;
  perform private.ensure_wallet_account(v_user_id);
  perform 1 from public.wallet_accounts where user_id=v_user_id and account_status='active' for update;
  if not found then raise exception 'Wallet account is not active'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_reference,0));
  if exists(select 1 from public.wallet_deposit_requests d where private.wallet_deposit_reference_code(d.payment_reference)=v_reference) then
    raise exception 'This payment reference has already been submitted';
  end if;
  insert into public.wallet_deposit_requests(
    user_id, deposit_kind, requested_amount_kes, payment_reference
  ) values (
    v_user_id, 'normal', p_amount_kes, v_reference
  ) returning id into v_request_id;
  return v_request_id;
exception when unique_violation then
  raise exception 'This payment reference or saving request has already been submitted';
end;
$function$;

CREATE OR REPLACE FUNCTION private.submit_wallet_challenge_payment(p_challenge_id uuid, p_challenge_date date, p_payment_reference text)
 RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_challenge public.wallet_challenges%rowtype;
  v_request_id uuid;
  v_reference text := private.wallet_deposit_reference_code(p_payment_reference);
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  perform 1 from public.wallet_accounts where user_id=v_user_id and account_status='active' for update;
  if not found then raise exception 'Wallet account is not active'; end if;
  select * into v_challenge
    from public.wallet_challenges
   where id = p_challenge_id and user_id = v_user_id;
  if not found then raise exception 'Saving challenge not found'; end if;
  if v_challenge.challenge_status <> 'active' then raise exception 'This challenge is not active'; end if;
  if p_challenge_date < v_challenge.start_date
     or p_challenge_date > v_challenge.end_date
     or p_challenge_date > v_today then
    raise exception 'Only today or a missed challenge date can be covered';
  end if;
  if v_reference is null then
    raise exception 'Enter a valid payment reference';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_reference,0));
  if exists(select 1 from public.wallet_deposit_requests d where private.wallet_deposit_reference_code(d.payment_reference)=v_reference) then
    raise exception 'This payment reference has already been submitted';
  end if;
  insert into public.wallet_deposit_requests(
    user_id, deposit_kind, requested_amount_kes, payment_reference,
    challenge_id, challenge_date
  ) values (
    v_user_id, 'daily_challenge', v_challenge.daily_amount_kes, v_reference,
    v_challenge.id, p_challenge_date
  ) returning id into v_request_id;
  return v_request_id;
exception when unique_violation then
  raise exception 'This payment reference or challenge date has already been submitted';
end;
$function$;

create or replace function public.start_wallet_challenge(p_daily_amount_kes bigint,p_start_date date,p_period_days integer)
returns uuid language sql set search_path to '' as $$ select private.start_wallet_challenge(p_daily_amount_kes,p_start_date,p_period_days) $$;
create or replace function public.submit_wallet_deposit(p_amount_kes bigint,p_payment_reference text)
returns uuid language sql set search_path to '' as $$ select private.submit_wallet_deposit(p_amount_kes,p_payment_reference) $$;
create or replace function public.submit_wallet_challenge_payment(p_challenge_id uuid,p_challenge_date date,p_payment_reference text)
returns uuid language sql set search_path to '' as $$ select private.submit_wallet_challenge_payment(p_challenge_id,p_challenge_date,p_payment_reference) $$;

revoke all on function private.start_wallet_challenge(bigint,date,integer),private.submit_wallet_deposit(bigint,text),private.submit_wallet_challenge_payment(uuid,date,text) from public,anon,authenticated;
revoke all on function public.start_wallet_challenge(bigint,date,integer),public.submit_wallet_deposit(bigint,text),public.submit_wallet_challenge_payment(uuid,date,text) from public,anon,authenticated;
grant execute on function private.start_wallet_challenge(bigint,date,integer),private.submit_wallet_deposit(bigint,text),private.submit_wallet_challenge_payment(uuid,date,text) to authenticated;
grant execute on function public.start_wallet_challenge(bigint,date,integer),public.submit_wallet_deposit(bigint,text),public.submit_wallet_challenge_payment(uuid,date,text) to authenticated;

-- These were historical column grants. Customer reads and other protected financial modules remain unchanged.
revoke insert,update,delete on public.wallet_accounts,public.wallet_challenges,public.wallet_deposit_requests from anon,authenticated;
revoke insert(user_id) on public.wallet_accounts from anon,authenticated;
revoke insert(user_id,daily_amount_kes,start_date,period_days,end_date),update(challenge_status) on public.wallet_challenges from anon,authenticated;
revoke insert(user_id,deposit_kind,requested_amount_kes,payment_reference,challenge_id,challenge_date) on public.wallet_deposit_requests from anon,authenticated;
