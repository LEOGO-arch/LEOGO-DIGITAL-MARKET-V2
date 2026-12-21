-- Staging ONLY. All fixture changes are rolled back inside this block; pg_net never sends.
do $test$
declare
  v_admin uuid;
  v_partner uuid;
  v_email text;
  v_record uuid := gen_random_uuid();
  v_event text;
  v_count int;
begin
  if position('uxikemfrzqatsbqutida' in pg_get_functiondef('private.dispatch_order_email_job(uuid)'::regprocedure))=0 then
    raise exception 'Must run on isolated staging';
  end if;
  if coalesce((select enabled from public.email_notification_settings where id=1),true) then
    raise exception 'Disable staging sender before running fixture';
  end if;
  select a.user_id into v_admin from public.admin_users a where a.status='active' limit 1;
  select s.user_id,u.email into v_partner,v_email from public.seller_accounts s
    join auth.users u on u.id=s.user_id
    where u.email_confirmed_at is not null and u.email is not null
      and not exists(select 1 from public.admin_users a where a.user_id=s.user_id)
    limit 1;
  if v_admin is null or v_partner is null then raise exception 'Missing test fixture accounts'; end if;
  begin
    perform set_config('request.jwt.claim.sub',v_partner::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_partner,'role','authenticated')::text,true);
    insert into public.advertisement_requests(id,user_id,requester_name,requester_phone,request_details,status)
      values(v_record,v_partner,'Staging test','0700000000','Rollback-only approval email test','pending');
    update public.advertisement_requests set status='approved' where id=v_record;
    select count(*) into v_count from public.order_email_outbox where event_key like 'partner_approval_advertisement_requests_status_'||v_record::text||'_%';
    if v_count<>0 then raise exception 'Non-admin action queued an email'; end if;

    perform set_config('request.jwt.claim.sub',v_admin::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_admin,'role','authenticated')::text,true);
    update public.advertisement_requests set status='rejected' where id=v_record;
    select count(*) into v_count from public.order_email_outbox where event_key like 'partner_approval_advertisement_requests_status_'||v_record::text||'_%';
    if v_count<>0 then raise exception 'Rejection queued an approval email'; end if;
    update public.advertisement_requests set status='approved' where id=v_record;
    v_event := 'partner_approval_advertisement_requests_status_'||v_record::text||'_'||txid_current()::text;
    if not exists(select 1 from public.order_email_outbox where event_key=v_event
        and recipient_email=v_email and status='pending' and order_id is null
        and template_data->>'purpose'='partner_approval') then
      raise exception 'Admin approval did not queue correct recipient and template';
    end if;
    update public.advertisement_requests set status='approved' where id=v_record;
    select count(*) into v_count from public.order_email_outbox where event_key=v_event;
    if v_count<>1 then raise exception 'Duplicate approval email'; end if;
    raise exception using errcode='P0002',message='intentional fixture rollback';
  exception when no_data_found then
    if SQLERRM<>'intentional fixture rollback' then raise; end if;
  end;
  if exists(select 1 from public.advertisement_requests where id=v_record)
      or exists(select 1 from public.order_email_outbox where event_key=v_event) then
    raise exception 'Fixture rollback failed';
  end if;
end
$test$;

-- Staging only; rollback every fixture update.
do $test$
declare
  v_admin uuid;
  v_seller uuid;
  v_product uuid;
  v_email text;
  v_account_event text;
  v_product_event text;
begin
  if position('uxikemfrzqatsbqutida' in pg_get_functiondef('private.dispatch_order_email_job(uuid)'::regprocedure))=0 or
    coalesce((select enabled from public.email_notification_settings where id=1),true) then
    raise exception 'Must run on isolated staging with sender disabled';
  end if;
  select a.user_id into v_admin from public.admin_users a where a.status='active' limit 1;
  select s.user_id,p.id,u.email into v_seller,v_product,v_email
    from public.seller_accounts s join public.seller_products p on p.seller_id=s.user_id
      join auth.users u on u.id=s.user_id
    where u.email_confirmed_at is not null and u.email is not null limit 1;
  if v_admin is null or v_product is null then raise exception 'Missing seller/product fixture'; end if;
  begin
    perform set_config('request.jwt.claim.sub',v_admin::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_admin,'role','authenticated')::text,true);
    update public.seller_accounts set application_status='under_review' where user_id=v_seller;
    update public.seller_accounts set application_status='approved' where user_id=v_seller;
    update public.seller_products set product_approval_status='under_review' where id=v_product;
    update public.seller_products set product_approval_status='approved' where id=v_product;
    v_account_event := 'partner_approval_seller_accounts_application_status_'||v_seller::text||'_'||txid_current()::text;
    v_product_event := 'partner_approval_seller_products_product_approval_status_'||v_product::text||'_'||txid_current()::text;
    if (select count(*) from public.order_email_outbox where event_key in (v_account_event,v_product_event)
      and recipient_email=v_email and status='pending' and template_data->>'purpose'='partner_approval')<>2 then
      raise exception 'Account or product approval email was not queued correctly';
    end if;
    update public.seller_products set product_approval_status='approved' where id=v_product;
    if (select count(*) from public.order_email_outbox where event_key=v_product_event)<>1 then
      raise exception 'Duplicate product approval email';
    end if;
    raise exception using errcode='P0002',message='intentional fixture rollback';
  exception when no_data_found then
    if SQLERRM<>'intentional fixture rollback' then raise; end if;
  end;
  if exists(select 1 from public.order_email_outbox where event_key in (v_account_event,v_product_event)) then raise exception 'Fixture rollback failed'; end if;
end
$test$;
