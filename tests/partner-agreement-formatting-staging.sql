-- Staging only, rollback all publications and notices.
do $test$
declare v_admin uuid;v_seller uuid;v_old int;v_version int;v_previous jsonb;v_result jsonb;v_count int;v_denied boolean;
 v_terms text:='Staging formatting verification agreement only.'||chr(10)||'Second paragraph.';
 v_style jsonb:='{"font":"times","size":12,"color":"#123456","bold":true,"italic":false,"underline":true}'::jsonb;
 v_format jsonb;
begin
 if position('uxikemfrzqatsbqutida' in pg_get_functiondef('private.dispatch_order_email_job(uuid)'::regprocedure))=0 or coalesce((select enabled from public.email_notification_settings where id=1),true) then raise exception 'Staging only with email disabled';end if;
 select user_id into v_admin from public.admin_users where role='super_admin' and status='active' limit 1;
 select user_id into v_seller from public.seller_accounts s where not exists(select 1 from public.admin_users a where a.user_id=s.user_id) limit 1;
 select version,formatting into v_old,v_previous from public.leogo_partner_terms where partner_type='seller' order by version desc limit 1;
 if v_admin is null or v_seller is null or v_old is null then raise exception 'Missing fixtures';end if;
 v_format:=jsonb_build_object('default',v_style,'lines',jsonb_build_object('1',v_style||'{"font":"courier","color":"#445566"}'::jsonb));
 begin
  perform set_config('request.jwt.claim.sub',v_seller::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_seller,'role','authenticated')::text,true);
  v_denied:=false;
  begin perform public.leogo_admin_publish_formatted_partner_terms('seller',v_terms,v_format);
  exception when others then if SQLERRM not like '%permission required%' then raise;end if;v_denied:=true;end;
  if not v_denied then raise exception 'Seller could publish';end if;
  perform set_config('request.jwt.claim.sub',v_admin::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_admin,'role','authenticated')::text,true);
  v_denied:=false;
  begin perform public.leogo_admin_publish_formatted_partner_terms('seller',v_terms,jsonb_build_object('default',v_style||'{"color":"<script>"}'::jsonb,'lines','{}'::jsonb));
  exception when others then if SQLERRM not like '%Invalid agreement formatting%' then raise;end if;v_denied:=true;end;
  if not v_denied then raise exception 'Unsafe color passed';end if;
  v_version:=(public.leogo_admin_publish_formatted_partner_terms('seller',v_terms,v_format)->>'version')::int;
  if v_version<>v_old+1 then raise exception 'Version increment failed';end if;
  if (select formatting from public.leogo_partner_terms where partner_type='seller' and version=v_old) is distinct from v_previous then raise exception 'Old version changed';end if;
  select count(*) into v_count from public.partner_notifications where event_type='seller_agreement_updated' and metadata->>'version'=v_version::text;
  if v_count<>(select count(*) from public.seller_accounts) then raise exception 'Publication notices lost';end if;
  perform set_config('request.jwt.claim.sub',v_seller::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_seller,'role','authenticated')::text,true);
  v_result:=public.leogo_get_partner_terms('seller');
  if v_result->'formatting' is distinct from v_format or v_result->>'terms_text' is distinct from v_terms or coalesce((v_result->>'accepted')::boolean,true) then raise exception 'Formatted retrieval or version acceptance failed';end if;
  perform public.leogo_accept_partner_terms('seller',v_version);
  if not (public.leogo_get_partner_terms('seller')->>'accepted')::boolean then raise exception 'Acceptance failed';end if;
  raise exception using errcode='P0002',message='intentional format test rollback';
 exception when no_data_found then if SQLERRM<>'intentional format test rollback' then raise;end if;end;
 if exists(select 1 from public.leogo_partner_terms where partner_type='seller' and version=v_version) then raise exception 'Test rollback failed';end if;
 if has_function_privilege('anon','public.leogo_admin_publish_formatted_partner_terms(text,text,jsonb)','execute') then raise exception 'Unexpected anonymous grant';end if;
end;
$test$;
