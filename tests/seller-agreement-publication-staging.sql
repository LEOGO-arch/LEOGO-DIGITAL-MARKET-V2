-- Staging only; no committed version or outbound email.
do $test$
declare
  v_admin uuid;
  v_candidate uuid;
  v_seller uuid;
  v_version integer;
  v_notifications int;
  v_emails int;
  v_rejected boolean := false;
begin
  if position('uxikemfrzqatsbqutida' in pg_get_functiondef('private.dispatch_order_email_job(uuid)'::regprocedure))=0
     or coalesce((select enabled from public.email_notification_settings where id=1),true) then
    raise exception 'Must run on isolated staging with sender disabled';
  end if;
  for v_candidate in select a.user_id from public.admin_users a where a.status='active' loop
    perform set_config('request.jwt.claim.sub',v_candidate::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_candidate,'role','authenticated')::text,true);
    if private.is_leogo_admin('settings.manage') then v_admin:=v_candidate;exit;end if;
  end loop;
  select s.user_id into v_seller from public.seller_accounts s
  where not exists(select 1 from public.admin_users a where a.user_id=s.user_id) limit 1;
  if v_admin is null or v_seller is null then raise exception 'Missing staging fixtures';end if;
  select count(*) into v_notifications from public.seller_accounts;
  select count(*) into v_emails from public.seller_accounts s join auth.users u on u.id=s.user_id
    where u.email_confirmed_at is not null and nullif(btrim(u.email),'') is not null;
  begin
    perform set_config('request.jwt.claim.sub',v_seller::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_seller,'role','authenticated')::text,true);
    begin
      perform public.leogo_admin_publish_partner_terms('seller','Staging unauthorized agreement publication test only.');
    exception when others then
      if SQLERRM not like '%permission required%' then raise; end if;
      v_rejected:=true;
    end;
    if not v_rejected then raise exception 'Seller published terms without admin authorization';end if;
    perform set_config('request.jwt.claim.sub',v_admin::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_admin,'role','authenticated')::text,true);
    v_version:=(public.leogo_admin_publish_partner_terms('seller','Staging rollback-only seller agreement publication notification test.') ->> 'version')::integer;
    if (select count(*) from public.partner_notifications where event_type='seller_agreement_updated'
      and partner_type='seller' and metadata->>'version'=v_version::text and action_view='profile')<>v_notifications then
      raise exception 'Dashboard notifications missing or duplicated';
    end if;
    if (select count(*) from public.order_email_outbox o join public.seller_accounts s
      on o.event_key='seller_agreement_'||v_version::text||'_'||s.user_id::text
      join auth.users u on u.id=s.user_id
      where o.recipient_email=btrim(u.email) and u.email_confirmed_at is not null and o.status='pending'
      and o.template_data->>'agreement_version'=v_version::text)<>v_emails then
      raise exception 'Email recipients missing or duplicated';
    end if;
    perform set_config('request.jwt.claim.sub',v_seller::text,true);
    perform set_config('request.jwt.claims',jsonb_build_object('sub',v_seller,'role','authenticated')::text,true);
    if coalesce((public.leogo_get_partner_terms('seller')->>'accepted')::boolean,true) then
      raise exception 'New version incorrectly inherited acceptance';
    end if;
    perform public.leogo_accept_partner_terms('seller',v_version);
    if not coalesce((public.leogo_get_partner_terms('seller')->>'accepted')::boolean,false) then
      raise exception 'Acceptance did not persist';
    end if;
    raise exception using errcode='P0002',message='intentional agreement test rollback';
  exception when no_data_found then
    if SQLERRM<>'intentional agreement test rollback' then raise;end if;
  end;
  if exists(select 1 from public.leogo_partner_terms where partner_type='seller' and version=v_version)
     or exists(select 1 from public.partner_notifications where event_type='seller_agreement_updated' and metadata->>'version'=v_version::text)
     or exists(select 1 from public.order_email_outbox where left(event_key,17+length(v_version::text)+1)='seller_agreement_'||v_version::text||'_') then
    raise exception 'Fixture rollback failed';
  end if;
  if has_function_privilege('anon','private.notify_seller_agreement_publication()','execute')
     or has_function_privilege('authenticated','private.notify_seller_agreement_publication()','execute') then
    raise exception 'Unexpected execution grant';
  end if;
end
$test$;
