-- Transactional partner approval emails. Reuses the existing email outbox and worker.
-- No historical backfill, no credentials, no changes to approval or payment authorization.
create unique index if not exists partner_approval_email_event_uidx
  on public.order_email_outbox(event_key)
  where left(event_key,17)='partner_approval_';

create or replace function private.queue_partner_approval_email()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_new jsonb := to_jsonb(new);
  v_old_status text;
  v_user uuid;
  v_record uuid;
  v_email text;
  v_label text := tg_argv[3];
  v_approved text := tg_argv[4];
  v_destination text := 'https://leogo.co.ke/partner/';
  v_verb text;
  v_event text;
begin
  -- Only the authoritative admin-side transition may enqueue a message.
  if tg_table_schema<>'public' or (select auth.uid()) is null
      or not coalesce(private.is_leogo_admin(null::text),false) then
    return new;
  end if;
  if tg_op='UPDATE' then
    v_old_status := to_jsonb(old)->>tg_argv[0];
  end if;
  if (v_new->>tg_argv[0]) is distinct from v_approved
     or v_old_status is not distinct from v_approved then
    return new;
  end if;

  v_record := (v_new->>tg_argv[2])::uuid;
  v_user := (v_new->>tg_argv[1])::uuid;

  -- Accommodation properties and units use internal host/property identifiers.
  if tg_table_name='accommodation_properties' then
    select h.user_id into v_user from public.accommodation_hosts h where h.id=v_user;
  elsif tg_table_name='accommodation_units' then
    select h.user_id into v_user from public.accommodation_properties p
      join public.accommodation_hosts h on h.id=p.host_id where p.id=v_user;
  elsif tg_table_name='pickup_station_applications' then
    v_destination := 'https://leogo.co.ke/pickup/';
  elsif tg_table_name='advertisement_requests' then
    -- The advertisement request table also contains non-partners.
    if not (
      exists(select 1 from public.seller_accounts where user_id=v_user) or
      exists(select 1 from public.service_provider_accounts where user_id=v_user) or
      exists(select 1 from public.transport_provider_accounts where user_id=v_user) or
      exists(select 1 from public.pickup_station_applications where user_id=v_user) or
      exists(select 1 from public.accommodation_hosts where user_id=v_user) or
      exists(select 1 from public.cyber_provider_accounts where user_id=v_user) or
      exists(select 1 from public.health_medicine_accounts where user_id=v_user) or
      exists(select 1 from public.premium_profiles where user_id=v_user)
    ) then return new; end if;
  end if;

  -- Never use the form's contact address, payout details or unverified email.
  select nullif(btrim(u.email),'') into v_email
    from auth.users u where u.id=v_user and u.email_confirmed_at is not null;
  if v_email is null or v_record is null then return new; end if;

  v_verb := case when v_approved='confirmed' then 'confirmed' else 'approved' end;
  -- An UPDATE setting approved to approved is ignored. A later genuine
  -- re-approval is a new event; repeated calls within one transaction dedupe.
  v_event := 'partner_approval_'||tg_table_name||'_'||tg_argv[0]||'_'||
    v_record::text||'_'||txid_current()::text;

  insert into public.order_email_outbox(event_key,recipient_email,recipient_name,subject,template_data,status)
  values(v_event,v_email,'LEOGO Partner','LEOGO: Your '||v_label||' has been '||v_verb,
    jsonb_build_object(
      'kind','admin_custom',
      'purpose','partner_approval',
      'customer_name','LEOGO Partner',
      'custom_message','Your '||v_label||' has been '||v_verb||
        ' by LEOGO. Sign in to your account to review the decision and any next steps: '||
        v_destination||'. This is an automatic service notification.'
    ),'pending')
  on conflict (event_key) where left(event_key,17)='partner_approval_' do nothing;
  return new;
exception when others then
  -- Fail open for approvals, not for email. Error details can contain PII;
  -- log only the SQLSTATE, never the recipient or submitted data.
  raise warning 'Partner approval email enqueue failed (SQLSTATE %)',SQLSTATE;
  return new;
end;
$function$;
revoke all on function private.queue_partner_approval_email() from public,anon,authenticated;

drop trigger if exists partner_email_application_status on public.seller_accounts;
create trigger partner_email_application_status after insert or update of application_status on public.seller_accounts
for each row execute function private.queue_partner_approval_email('application_status','user_id','user_id','Seller account','approved');

drop trigger if exists partner_email_product_approval_status on public.seller_products;
create trigger partner_email_product_approval_status after insert or update of product_approval_status on public.seller_products
for each row execute function private.queue_partner_approval_email('product_approval_status','seller_id','id','Product listing','approved');

drop trigger if exists partner_email_flash_sale_status on public.seller_products;
create trigger partner_email_flash_sale_status after insert or update of flash_sale_status on public.seller_products
for each row execute function private.queue_partner_approval_email('flash_sale_status','seller_id','id','Product flash sale','approved');

drop trigger if exists partner_email_application_status on public.service_provider_accounts;
create trigger partner_email_application_status after insert or update of application_status on public.service_provider_accounts
for each row execute function private.queue_partner_approval_email('application_status','user_id','user_id','Service Provider account','approved');

drop trigger if exists partner_email_approval_status on public.service_provider_services;
create trigger partner_email_approval_status after insert or update of approval_status on public.service_provider_services
for each row execute function private.queue_partner_approval_email('approval_status','provider_id','id','Service listing','approved');

drop trigger if exists partner_email_flash_sale_status on public.service_provider_services;
create trigger partner_email_flash_sale_status after insert or update of flash_sale_status on public.service_provider_services
for each row execute function private.queue_partner_approval_email('flash_sale_status','provider_id','id','Service flash sale','approved');

drop trigger if exists partner_email_application_status on public.transport_provider_accounts;
create trigger partner_email_application_status after insert or update of application_status on public.transport_provider_accounts
for each row execute function private.queue_partner_approval_email('application_status','user_id','user_id','Transport Provider account','approved');

drop trigger if exists partner_email_approval_status on public.transport_provider_vehicles;
create trigger partner_email_approval_status after insert or update of approval_status on public.transport_provider_vehicles
for each row execute function private.queue_partner_approval_email('approval_status','provider_id','id','Vehicle registration','approved');

drop trigger if exists partner_email_application_status on public.pickup_station_applications;
create trigger partner_email_application_status after insert or update of application_status on public.pickup_station_applications
for each row execute function private.queue_partner_approval_email('application_status','user_id','id','Pickup Station application','approved');

drop trigger if exists partner_email_verification_status on public.accommodation_hosts;
create trigger partner_email_verification_status after insert or update of verification_status on public.accommodation_hosts
for each row execute function private.queue_partner_approval_email('verification_status','user_id','id','Accommodation Provider account','approved');

drop trigger if exists partner_email_approval_status on public.accommodation_properties;
create trigger partner_email_approval_status after insert or update of approval_status on public.accommodation_properties
for each row execute function private.queue_partner_approval_email('approval_status','host_id','id','Property listing','approved');

drop trigger if exists partner_email_approval_status on public.accommodation_units;
create trigger partner_email_approval_status after insert or update of approval_status on public.accommodation_units
for each row execute function private.queue_partner_approval_email('approval_status','property_id','id','Accommodation unit','approved');

drop trigger if exists partner_email_application_status on public.cyber_provider_accounts;
create trigger partner_email_application_status after insert or update of application_status on public.cyber_provider_accounts
for each row execute function private.queue_partner_approval_email('application_status','user_id','user_id','Cyber and Branding Provider account','approved');

drop trigger if exists partner_email_approval_status on public.cyber_products;
create trigger partner_email_approval_status after insert or update of approval_status on public.cyber_products
for each row execute function private.queue_partner_approval_email('approval_status','provider_id','id','Product listing','approved');

drop trigger if exists partner_email_approval_status on public.cyber_services;
create trigger partner_email_approval_status after insert or update of approval_status on public.cyber_services
for each row execute function private.queue_partner_approval_email('approval_status','provider_id','id','Service listing','approved');

drop trigger if exists partner_email_flash_sale_status on public.cyber_services;
create trigger partner_email_flash_sale_status after insert or update of flash_sale_status on public.cyber_services
for each row execute function private.queue_partner_approval_email('flash_sale_status','provider_id','id','Service flash sale','approved');

drop trigger if exists partner_email_application_status on public.health_medicine_accounts;
create trigger partner_email_application_status after insert or update of application_status on public.health_medicine_accounts
for each row execute function private.queue_partner_approval_email('application_status','user_id','user_id','Partner account','approved');

drop trigger if exists partner_email_approval_status on public.health_medicine_products;
create trigger partner_email_approval_status after insert or update of approval_status on public.health_medicine_products
for each row execute function private.queue_partner_approval_email('approval_status','provider_id','id','Submitted listing','approved');

drop trigger if exists partner_email_approval_status on public.health_specialist_services;
create trigger partner_email_approval_status after insert or update of approval_status on public.health_specialist_services
for each row execute function private.queue_partner_approval_email('approval_status','provider_id','id','Submitted service','approved');

drop trigger if exists partner_email_application_status on public.premium_profiles;
create trigger partner_email_application_status after insert or update of application_status on public.premium_profiles
for each row execute function private.queue_partner_approval_email('application_status','user_id','user_id','Partner account','approved');

drop trigger if exists partner_email_approval_status on public.market_day_offers;
create trigger partner_email_approval_status after insert or update of approval_status on public.market_day_offers
for each row execute function private.queue_partner_approval_email('approval_status','seller_id','id','Market Day offer','approved');

drop trigger if exists partner_email_status on public.partner_profile_change_requests;
create trigger partner_email_status after insert or update of status on public.partner_profile_change_requests
for each row execute function private.queue_partner_approval_email('status','partner_id','id','Profile change','approved');

drop trigger if exists partner_email_status on public.advertisement_requests;
create trigger partner_email_status after insert or update of status on public.advertisement_requests
for each row execute function private.queue_partner_approval_email('status','user_id','id','Advertisement request','approved');

drop trigger if exists partner_email_status on public.seller_settlement_accounts;
create trigger partner_email_status after insert or update of status on public.seller_settlement_accounts
for each row execute function private.queue_partner_approval_email('status','seller_id','id','Settlement account','approved');

drop trigger if exists partner_email_status on public.service_provider_settlement_accounts;
create trigger partner_email_status after insert or update of status on public.service_provider_settlement_accounts
for each row execute function private.queue_partner_approval_email('status','provider_id','id','Settlement account','approved');

drop trigger if exists partner_email_status on public.transport_provider_settlement_accounts;
create trigger partner_email_status after insert or update of status on public.transport_provider_settlement_accounts
for each row execute function private.queue_partner_approval_email('status','provider_id','id','Settlement account','approved');

drop trigger if exists partner_email_payment_status on public.partner_billing_payments;
create trigger partner_email_payment_status after insert or update of payment_status on public.partner_billing_payments
for each row execute function private.queue_partner_approval_email('payment_status','user_id','id','Partner billing payment','confirmed');

