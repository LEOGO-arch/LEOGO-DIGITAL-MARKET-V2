
-- Transaction-specific withdrawal SMS challenge; existing withdrawal requests and balances untouched.
create table private.wallet_withdrawal_otp (
 user_id uuid primary key references auth.users(id) on delete cascade,
 challenge_id uuid not null unique, request_id uuid not null, session_id uuid not null,
 phone text not null, amount numeric(14,2) not null, method text not null,
 account_name text not null, account_number text not null,
 pin_hash text not null, code_hash text,
 expires_at timestamptz not null, issued_at timestamptz not null,
 delivered_at timestamptz, consumed_at timestamptz, withdrawal_id uuid,
 window_start timestamptz not null, send_count integer not null check(send_count between 1 and 5),
 failed_attempts integer not null default 0 check(failed_attempts between 0 and 5), locked_until timestamptz
);
alter table private.wallet_withdrawal_otp enable row level security;
revoke all on private.wallet_withdrawal_otp from public,anon,authenticated,service_role;
-- Only Auth-confirmed Kenyan phone, also matches registered callback phone. Recent linking/change cools down.
create function private.wallet_verified_withdrawal_phone(p_user uuid) returns text
language sql security definer set search_path='' as $$
 select regexp_replace(u.phone,'[^0-9]','','g')
 from auth.users u join public.customer_profiles c on c.user_id=u.id
 where u.id=p_user and u.phone_confirmed_at <= now()-interval '24 hours'
 and regexp_replace(u.phone,'[^0-9]','','g') ~ '^254[17][0-9]{8}$'
 and regexp_replace(regexp_replace(coalesce(c.phone,''),'[^0-9]','','g'),'^0','254')=regexp_replace(u.phone,'[^0-9]','','g')
$$;
revoke all on function private.wallet_verified_withdrawal_phone(uuid) from public,anon,authenticated,service_role;
-- Service-only entry point, called after Edge validates the customer's bearer token with Auth.
-- The PIN guard retains the prior shared lockout; no PIN or OTP is persisted in plain text.
create function public.wallet_issue_withdrawal_otp(p_user uuid,p_session uuid,p_amount numeric,p_method text,p_name text,p_number text,p_request uuid,p_pin text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 v_otp private.wallet_withdrawal_otp%rowtype; v_phone text; v_pin_result text; v_balance numeric; v_reserved numeric;
 v_hash text; v_code text; v_bytes bytea; v_n integer; v_id uuid:=gen_random_uuid();
 v_old public.wallet_withdrawal_requests%rowtype; v_sub text;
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
 v_phone:=private.wallet_verified_withdrawal_phone(p_user);
 if v_phone is null then return jsonb_build_object('success',false,'code','verified_phone_required'); end if;
 if v_otp.issued_at>now()-interval '60 seconds' or (v_otp.window_start>now()-interval '1 hour' and v_otp.send_count>=5) then
  return jsonb_build_object('success',false,'code','otp_rate_limited');
 end if;
 select coalesce(sum(case when direction='credit' then amount_kes else -amount_kes end),0) into v_balance from public.wallet_ledger_entries where user_id=p_user and entry_type not in ('shopping_reward','reward_redemption','reward_redemption_restore');
 select coalesce(sum(requested_amount_kes),0) into v_reserved from public.wallet_withdrawal_requests where user_id=p_user and request_status='pending_call';
 if p_amount>greatest(0,v_balance-v_reserved) then return jsonb_build_object('success',false,'code','insufficient_withdrawable_balance'); end if;
 -- 24-bit rejection sampling avoids modulo bias.
 loop
  v_bytes:=extensions.gen_random_bytes(3);
  v_n:=get_byte(v_bytes,0)*65536+get_byte(v_bytes,1)*256+get_byte(v_bytes,2);
  exit when v_n<16000000;
 end loop;
 v_code:=lpad((v_n%1000000)::text,6,'0');
 insert into private.wallet_withdrawal_otp(user_id,challenge_id,request_id,session_id,phone,amount,method,account_name,account_number,pin_hash,code_hash,expires_at,issued_at,window_start,send_count,failed_attempts,locked_until)
 values(p_user,v_id,p_request,p_session,v_phone,p_amount,p_method,btrim(p_name),btrim(p_number),v_hash,extensions.crypt(v_code,extensions.gen_salt('bf',12)),now()+interval '5 minutes',now(),
 case when v_otp.window_start>now()-interval '1 hour' then v_otp.window_start else now() end,
 case when v_otp.window_start>now()-interval '1 hour' then v_otp.send_count+1 else 1 end,
 case when v_otp.locked_until is not null and v_otp.locked_until<=now() then 0 else coalesce(v_otp.failed_attempts,0) end,null)
 on conflict(user_id) do update set challenge_id=excluded.challenge_id,request_id=excluded.request_id,session_id=excluded.session_id,phone=excluded.phone,amount=excluded.amount,method=excluded.method,account_name=excluded.account_name,account_number=excluded.account_number,pin_hash=excluded.pin_hash,code_hash=excluded.code_hash,expires_at=excluded.expires_at,issued_at=excluded.issued_at,delivered_at=null,consumed_at=null,withdrawal_id=null,window_start=excluded.window_start,send_count=excluded.send_count,failed_attempts=excluded.failed_attempts,locked_until=null;
 return jsonb_build_object('success',true,'code','issued','challenge_id',v_id,'otp',v_code,'phone',v_phone,'amount',p_amount);
end $$;
revoke all on function public.wallet_issue_withdrawal_otp(uuid,uuid,numeric,text,text,text,uuid,text) from public,anon,authenticated;
grant execute on function public.wallet_issue_withdrawal_otp(uuid,uuid,numeric,text,text,text,uuid,text) to service_role;
create function public.wallet_mark_withdrawal_otp_sent(p_user uuid,p_challenge uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 update private.wallet_withdrawal_otp set delivered_at=now()
 where user_id=p_user and challenge_id=p_challenge and delivered_at is null and consumed_at is null and expires_at>now();
 return found;
end $$;
revoke all on function public.wallet_mark_withdrawal_otp_sent(uuid,uuid) from public,anon,authenticated;
grant execute on function public.wallet_mark_withdrawal_otp_sent(uuid,uuid) to service_role;
create function private.confirm_wallet_withdrawal_otp(p_challenge uuid,p_code text) returns jsonb
language plpgsql security definer set search_path='' as $$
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
 select coalesce(sum(requested_amount_kes),0) into v_reserved from public.wallet_withdrawal_requests where user_id=v_user and request_status='pending_call';
 if v_otp.amount>greatest(0,v_balance-v_reserved) then return jsonb_build_object('success',false,'code','insufficient_withdrawable_balance'); end if;
 insert into public.wallet_withdrawal_requests(user_id,requested_amount_kes,settlement_method,account_name,account_number,customer_phone_snapshot,client_request_id)
 values(v_user,v_otp.amount,v_otp.method,v_otp.account_name,v_otp.account_number,v_otp.phone,v_otp.request_id) returning id into v_id;
 update private.wallet_withdrawal_otp set consumed_at=now(),withdrawal_id=v_id,code_hash=null,failed_attempts=0,locked_until=null where user_id=v_user;
 return jsonb_build_object('success',true,'code','submitted','request_id',v_id);
end $$;
revoke all on function private.confirm_wallet_withdrawal_otp(uuid,text) from public,anon,service_role;
grant execute on function private.confirm_wallet_withdrawal_otp(uuid,text) to authenticated;
create function public.confirm_wallet_withdrawal_otp(p_challenge uuid,p_code text) returns jsonb language sql security invoker set search_path='' as $$ select private.confirm_wallet_withdrawal_otp(p_challenge,p_code) $$;
revoke all on function public.confirm_wallet_withdrawal_otp(uuid,text) from public,anon,service_role;
grant execute on function public.confirm_wallet_withdrawal_otp(uuid,text) to authenticated;
-- Old clients cannot bypass the transaction code; refresh message, not an alternate submission path.
create or replace function public.submit_wallet_withdrawal(p_amount_kes numeric,p_settlement_method text,p_account_name text,p_account_number text,p_client_request_id uuid,p_pin text) returns jsonb
language sql security invoker set search_path='' as $$ select jsonb_build_object('success',false,'code','otp_required') $$;
revoke all on function private.submit_wallet_withdrawal(numeric,text,text,text,uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.submit_wallet_withdrawal(numeric,text,text,text,uuid,text) from public,anon,service_role;
grant execute on function public.submit_wallet_withdrawal(numeric,text,text,text,uuid,text) to authenticated;
