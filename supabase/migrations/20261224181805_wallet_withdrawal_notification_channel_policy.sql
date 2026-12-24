
-- Approval SMS only; authorization, rejection and completed payout use verified email and existing in-app notification.
create or replace function private.wallet_approved_debits_verified(p_withdrawal uuid) returns boolean language sql security definer set search_path='' as $$
 select exists(select 1 from public.wallet_withdrawal_requests w where w.id=p_withdrawal and w.request_status in ('approved_processing','completed') and w.approved_at is not null and w.approved_by is not null
 and exists(select 1 from private.wallet_withdrawal_verifications v where v.withdrawal_id=w.id and v.verified_phone=private.wallet_normalize_contact_phone(w.customer_phone_snapshot))
 and exists(select 1 from public.wallet_ledger_entries l where l.withdrawal_request_id=w.id and l.user_id=w.user_id and l.entry_type='withdrawal' and l.direction='debit' and l.amount_kes=w.requested_amount_kes)
 and (w.withdrawal_fee_kes=0 or exists(select 1 from public.wallet_ledger_entries l where l.withdrawal_request_id=w.id and l.user_id=w.user_id and l.entry_type='withdrawal_fee' and l.direction='debit' and l.amount_kes=w.withdrawal_fee_kes)))
$$;
revoke all on function private.wallet_approved_debits_verified(uuid) from public,anon,authenticated,service_role;
create or replace function private.queue_wallet_withdrawal_status_sms(p_withdrawal uuid,p_kind text) returns boolean language plpgsql security definer set search_path='' as $$
declare w public.wallet_withdrawal_requests%rowtype; v_phone text; v_message text;
begin
 if p_kind is distinct from 'approved' then return false;end if;
 select * into w from public.wallet_withdrawal_requests where id=p_withdrawal;
 if not found or w.request_status<>'approved_processing' or not private.wallet_approved_debits_verified(w.id) then return false;end if;
 v_phone:=private.wallet_verified_withdrawal_phone(w.user_id);
 if v_phone is null or v_phone is distinct from private.wallet_normalize_contact_phone(w.customer_phone_snapshot) then return false;end if;
 v_message:='LEOGO: Your KSh '||to_char(w.requested_amount_kes,'FM999999990.00')||' withdrawal has been approved for payout. Fee KSh '||to_char(w.withdrawal_fee_kes,'FM999999990.00')||'. Open LEOGO for transfer status.';
 insert into public.order_sms_outbox(order_id,event_key,recipient_phone,message)
 values(null,'wallet_withdrawal_status:'||w.id::text||':approved',v_phone,v_message)
 on conflict(event_key) where event_key like 'wallet_withdrawal_status:%' do nothing;
 return true;
end $$;
revoke all on function private.queue_wallet_withdrawal_status_sms(uuid,text) from public,anon,authenticated,service_role;
create or replace function public.edge_wallet_withdrawal_sms_recipient_valid(p_job_id uuid,p_delivery_token uuid) returns boolean language sql security definer set search_path='' as $$
 select exists(select 1 from public.order_sms_outbox j join public.wallet_withdrawal_requests w on j.event_key='wallet_withdrawal_status:'||w.id::text||':approved'
 where j.id=p_job_id and j.delivery_token=p_delivery_token and j.status='sending' and j.sent_at is null
 and j.recipient_phone=private.wallet_verified_withdrawal_phone(w.user_id) and j.recipient_phone=private.wallet_normalize_contact_phone(w.customer_phone_snapshot)
 and private.wallet_approved_debits_verified(w.id))
$$;
revoke all on function public.edge_wallet_withdrawal_sms_recipient_valid(uuid,uuid) from public,anon,authenticated;
grant execute on function public.edge_wallet_withdrawal_sms_recipient_valid(uuid,uuid) to service_role;
create unique index if not exists wallet_withdrawal_email_event_uq on public.order_email_outbox(event_key) where event_key like 'wallet_withdrawal_status:%';
create or replace function private.wallet_verified_withdrawal_email(p_user uuid) returns text language sql security definer set search_path='' as $$
 select lower(btrim(email)) from auth.users where id=p_user and email_confirmed_at is not null and email is not null and email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'
$$;
revoke all on function private.wallet_verified_withdrawal_email(uuid) from public,anon,authenticated,service_role;
create or replace function private.queue_wallet_withdrawal_status_email(p_withdrawal uuid,p_kind text) returns boolean language plpgsql security definer set search_path='' as $$
declare w public.wallet_withdrawal_requests%rowtype; v_email text; v_title text; v_message text; v_amount text; v_destination text;
begin
 select * into w from public.wallet_withdrawal_requests where id=p_withdrawal;
 if not found or p_kind is null or p_kind not in ('authorized','completed','rejected') then return false;end if;
 v_email:=private.wallet_verified_withdrawal_email(w.user_id);
 if v_email is null then return false;end if;
 v_amount:=to_char(w.requested_amount_kes,'FM999999990.00');
 v_destination:=case w.settlement_method when 'mpesa' then 'M-Pesa wallet' when 'bank' then 'bank account' when 'sacco' then 'SACCO account' else 'verified payout account' end;
 if p_kind='authorized' then
  if w.request_status<>'pending_call' or not exists(select 1 from private.wallet_withdrawal_otp o where o.withdrawal_id=w.id and o.user_id=w.user_id and o.consumed_at is not null and o.request_id=w.client_request_id and o.amount=w.requested_amount_kes) then return false;end if;
  v_title:='LEOGO withdrawal request authorized';
  v_message:='Your KSh '||v_amount||' withdrawal request was successfully authorized. Transaction charge KSh '||to_char(w.withdrawal_fee_kes,'FM999999990.00')||'. Open Wallet & SACCO to check approval and transfer status.';
 elsif p_kind='completed' then
  if w.request_status<>'completed' or w.completed_at is null or length(btrim(coalesce(w.settlement_reference,'')))<6 or not private.wallet_approved_debits_verified(w.id) then return false;end if;
  v_title:='LEOGO withdrawal processed successfully';
  v_message:='Your withdrawal of KSh '||v_amount||' has been processed successfully. Payment has been sent to your '||v_destination||'. Check your balance and LEOGO wallet statement.';
 else
  if w.request_status<>'rejected' then return false;end if;
  v_title:='LEOGO withdrawal request not approved';
  v_message:='Your KSh '||v_amount||' withdrawal request was not approved. No withdrawal or transaction charge was deducted; reserved funds are released. Open Wallet & SACCO for details.';
 end if;
 insert into public.order_email_outbox(order_id,event_key,recipient_email,subject,template_data)
 values(null,'wallet_withdrawal_status:'||w.id::text||':'||p_kind,v_email,v_title,jsonb_build_object('kind','wallet_status','status',p_kind,'custom_message',v_message))
 on conflict(event_key) where event_key like 'wallet_withdrawal_status:%' do nothing;
 return true;
end $$;
revoke all on function private.queue_wallet_withdrawal_status_email(uuid,text) from public,anon,authenticated,service_role;
create or replace function public.edge_wallet_withdrawal_email_recipient_valid(p_job_id uuid,p_delivery_token uuid) returns boolean language sql security definer set search_path='' as $$
 select exists(select 1 from public.order_email_outbox j join public.wallet_withdrawal_requests w on j.event_key in ('wallet_withdrawal_status:'||w.id::text||':authorized','wallet_withdrawal_status:'||w.id::text||':completed','wallet_withdrawal_status:'||w.id::text||':rejected')
 where j.id=p_job_id and j.delivery_token=p_delivery_token and j.status='sending' and j.sent_at is null and j.template_data->>'kind'='wallet_status'
 and lower(j.recipient_email)=private.wallet_verified_withdrawal_email(w.user_id)
 and (j.event_key='wallet_withdrawal_status:'||w.id::text||':authorized'
 or (j.event_key='wallet_withdrawal_status:'||w.id::text||':completed' and w.request_status='completed' and w.completed_at is not null and length(btrim(coalesce(w.settlement_reference,'')))>=6 and private.wallet_approved_debits_verified(w.id))
 or (j.event_key='wallet_withdrawal_status:'||w.id::text||':rejected' and w.request_status='rejected')))
$$;
revoke all on function public.edge_wallet_withdrawal_email_recipient_valid(uuid,uuid) from public,anon,authenticated;
grant execute on function public.edge_wallet_withdrawal_email_recipient_valid(uuid,uuid) to service_role;
drop trigger if exists leogo_wallet_authorized_sms on private.wallet_withdrawal_otp;
drop trigger if exists leogo_wallet_completed_sms on public.wallet_withdrawal_requests;
create or replace function private.notify_wallet_withdrawal_authorized_email() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if NEW.consumed_at is not null and OLD.consumed_at is null and NEW.withdrawal_id is not null then perform private.queue_wallet_withdrawal_status_email(NEW.withdrawal_id,'authorized');end if;
 return NEW;
exception when others then raise warning 'Wallet authorization email queue failure (SQLSTATE %)',SQLSTATE;return NEW;
end $$;
revoke all on function private.notify_wallet_withdrawal_authorized_email() from public,anon,authenticated,service_role;
create trigger leogo_wallet_authorized_email after update of consumed_at on private.wallet_withdrawal_otp for each row execute function private.notify_wallet_withdrawal_authorized_email();
create or replace function private.notify_wallet_withdrawal_status_channels() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if NEW.request_status is distinct from OLD.request_status then
  if NEW.request_status='approved_processing' then perform private.queue_wallet_withdrawal_status_sms(NEW.id,'approved');
  elsif NEW.request_status in ('completed','rejected') then perform private.queue_wallet_withdrawal_status_email(NEW.id,NEW.request_status);end if;
 end if;
 return NEW;
exception when others then raise warning 'Wallet status notice queue failure (SQLSTATE %)',SQLSTATE;return NEW;
end $$;
revoke all on function private.notify_wallet_withdrawal_status_channels() from public,anon,authenticated,service_role;
create trigger leogo_wallet_status_channels after update of request_status on public.wallet_withdrawal_requests for each row execute function private.notify_wallet_withdrawal_status_channels();
