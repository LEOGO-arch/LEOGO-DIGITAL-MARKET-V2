-- Never charge when the statement fee configuration is missing or invalid.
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
 if v_rate is null or v_rate<0 then return jsonb_build_object('success',false,'code','wallet_settings_unavailable'); end if;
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

CREATE OR REPLACE FUNCTION public.get_wallet_statement_quote(p_statement_from date, p_statement_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_count integer;
  v_rate numeric(14,2);
begin
  if v_user_id is null then
    return jsonb_build_object('success',false,'code','authentication_required');
  end if;
  if p_statement_from is not null and p_statement_to is not null
    and p_statement_from>p_statement_to then
    return jsonb_build_object('success',false,'code','invalid_statement_period');
  end if;
  select count(*)::integer into v_count
  from public.wallet_ledger_entries
  where user_id=v_user_id
    and entry_type<>'statement_download_fee'
    and (p_statement_from is null or (created_at at time zone 'Africa/Nairobi')::date>=p_statement_from)
    and (p_statement_to is null or (created_at at time zone 'Africa/Nairobi')::date<=p_statement_to);
  select statement_fee_per_200_kes into v_rate from public.wallet_settings where id=1;
  if v_rate is null or v_rate<0 then return jsonb_build_object('success',false,'code','wallet_settings_unavailable'); end if;
  return jsonb_build_object(
    'success',true,
    'transaction_count',v_count,
    'fee_per_200_kes',v_rate,
    'charged_tiers',case when v_count=0 then 0 else ceil(v_count::numeric/200)::integer end,
    'fee_amount_kes',case when v_count=0 then 0 else ceil(v_count::numeric/200)*v_rate end
  );
end;
$function$;
