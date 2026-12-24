
-- Withdrawal SMS notices are independent from the payout decision and use the existing durable SMS outbox.
create unique index if not exists wallet_withdrawal_sms_event_uq on public.order_sms_outbox(event_key)
 where event_key like 'wallet_withdrawal_status:%';

create or replace function private.queue_wallet_withdrawal_status_sms(p_withdrawal uuid,p_kind text)
returns boolean language plpgsql security definer set search_path='' as $$
declare
 w public.wallet_withdrawal_requests%rowtype;
 v_phone text; v_amount text; v_destination text; v_message text;
begin
 select * into w from public.wallet_withdrawal_requests where id=p_withdrawal;
 if not found or p_kind is null or p_kind not in ('authorized','completed') then return false; end if;
 v_phone:=private.wallet_verified_withdrawal_phone(w.user_id);
 if v_phone is null or v_phone is distinct from private.wallet_normalize_contact_phone(w.customer_phone_snapshot) then return false; end if;
 v_amount:=to_char(w.requested_amount_kes,'FM999999990.00');
 v_destination:=case w.settlement_method when 'mpesa' then 'M-Pesa wallet' when 'bank' then 'bank account' when 'sacco' then 'SACCO account' else 'verified payout account' end;
 if p_kind='authorized' then
   -- The OTP is consumed only after a successful code comparison and creation of the request.
   if w.request_status<>'pending_call' or not exists(select 1 from private.wallet_withdrawal_otp o where o.withdrawal_id=w.id and o.user_id=w.user_id and o.consumed_at is not null and o.request_id=w.client_request_id and o.phone=v_phone and o.amount=w.requested_amount_kes) then return false; end if;
   v_message:='LEOGO: Your withdrawal request of KSh '||v_amount||' was successfully authorized. It is awaiting Admin verification. We will notify you when payment is sent.';
 else
   -- Never claim a transfer was successful at PIN verification, OTP entry or Admin approval alone.
   if w.request_status<>'completed' or w.completed_at is null or w.approved_at is null or w.approved_by is null
     or length(btrim(coalesce(w.settlement_reference,'')))<6
     or not exists(select 1 from private.wallet_withdrawal_verifications v where v.withdrawal_id=w.id and v.verified_phone=private.wallet_normalize_contact_phone(w.customer_phone_snapshot))
     or not exists(select 1 from public.wallet_ledger_entries l where l.withdrawal_request_id=w.id and l.user_id=w.user_id and l.entry_type='withdrawal' and l.direction='debit' and l.amount_kes=w.requested_amount_kes) then return false; end if;
   v_message:='LEOGO: Your withdrawal of KSh '||v_amount||' has been processed successfully. Payment has been sent to your '||v_destination||'. Check your balance.';
 end if;
 insert into public.order_sms_outbox(order_id,event_key,recipient_phone,message)
 values(null,'wallet_withdrawal_status:'||w.id::text||':'||p_kind,v_phone,v_message)
 on conflict(event_key) where event_key like 'wallet_withdrawal_status:%' do nothing;
 return true;
end $$;
revoke all on function private.queue_wallet_withdrawal_status_sms(uuid,text) from public,anon,authenticated,service_role;

create or replace function private.notify_wallet_withdrawal_authorized_sms() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if NEW.consumed_at is not null and OLD.consumed_at is null and NEW.withdrawal_id is not null then
   perform private.queue_wallet_withdrawal_status_sms(NEW.withdrawal_id,'authorized');
 end if;
 return NEW;
exception when others then
 raise warning 'Wallet authorization SMS queue failure (SQLSTATE %)',SQLSTATE;
 return NEW;
end $$;
revoke all on function private.notify_wallet_withdrawal_authorized_sms() from public,anon,authenticated,service_role;
drop trigger if exists leogo_wallet_authorized_sms on private.wallet_withdrawal_otp;
create trigger leogo_wallet_authorized_sms after update of consumed_at on private.wallet_withdrawal_otp for each row execute function private.notify_wallet_withdrawal_authorized_sms();

create or replace function private.notify_wallet_withdrawal_completed_sms() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if NEW.request_status='completed' and OLD.request_status is distinct from NEW.request_status then
   perform private.queue_wallet_withdrawal_status_sms(NEW.id,'completed');
 end if;
 return NEW;
exception when others then
 -- A message-queue failure must not roll back a verified real payout.
 raise warning 'Wallet payout SMS queue failure (SQLSTATE %)',SQLSTATE;
 return NEW;
end $$;
revoke all on function private.notify_wallet_withdrawal_completed_sms() from public,anon,authenticated,service_role;
drop trigger if exists leogo_wallet_completed_sms on public.wallet_withdrawal_requests;
create trigger leogo_wallet_completed_sms after update of request_status on public.wallet_withdrawal_requests for each row execute function private.notify_wallet_withdrawal_completed_sms();

-- Current recipient is rechecked by the trusted SMS worker immediately before every attempt.
-- No private phone/account/OTP information is returned by this service-only function.
create or replace function public.edge_wallet_withdrawal_sms_recipient_valid(p_job_id uuid,p_delivery_token uuid)
returns boolean language sql security definer set search_path='' as $$
 select exists(
  select 1 from public.order_sms_outbox j join public.wallet_withdrawal_requests w
   on j.event_key in ('wallet_withdrawal_status:'||w.id::text||':authorized','wallet_withdrawal_status:'||w.id::text||':completed')
  where j.id=p_job_id and j.delivery_token=p_delivery_token and j.status='sending' and j.sent_at is null
   and j.recipient_phone=private.wallet_verified_withdrawal_phone(w.user_id)
   and j.recipient_phone=private.wallet_normalize_contact_phone(w.customer_phone_snapshot)
   and (j.event_key='wallet_withdrawal_status:'||w.id::text||':authorized'
    or (w.request_status='completed' and w.completed_at is not null and w.approved_at is not null and w.approved_by is not null
     and length(btrim(coalesce(w.settlement_reference,'')))>=6
     and exists(select 1 from private.wallet_withdrawal_verifications v where v.withdrawal_id=w.id and v.verified_phone=j.recipient_phone)
     and exists(select 1 from public.wallet_ledger_entries l where l.withdrawal_request_id=w.id and l.user_id=w.user_id and l.entry_type='withdrawal' and l.direction='debit' and l.amount_kes=w.requested_amount_kes)))
 )
$$;
revoke all on function public.edge_wallet_withdrawal_sms_recipient_valid(uuid,uuid) from public,anon,authenticated;
grant execute on function public.edge_wallet_withdrawal_sms_recipient_valid(uuid,uuid) to service_role;
