-- Staging only. No real signature, acceptance or agreement changes survive.
do $test$
declare
 v_super uuid;
 v_seller uuid;
 v_version integer;
 v_png text := 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aXioAAAAASUVORK5CYII=';
 v_data jsonb;
 v_denied boolean;
begin
 if position('uxikemfrzqatsbqutida' in pg_get_functiondef('private.dispatch_order_email_job(uuid)'::regprocedure))=0 then raise exception 'Staging only';end if;
 select user_id into v_super from public.admin_users where role='super_admin' and status='active' limit 1;
 select user_id into v_seller from public.seller_accounts s where not exists(select 1 from public.admin_users a where a.user_id=s.user_id) limit 1;
 select max(version) into v_version from public.leogo_partner_terms where partner_type='seller';
 if v_super is null or v_seller is null or v_version is null then raise exception 'Missing fixtures';end if;
 if exists(select 1 from private.seller_agreement_countersignatures where version=v_version) then raise exception 'Staging version already signed';end if;
 begin
  perform set_config('request.jwt.claim.sub',v_seller::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_seller,'role','authenticated')::text,true);
  v_denied:=false;
  begin perform public.leogo_admin_sign_seller_agreement(v_version,'Staging Test',v_png);
  exception when others then if SQLERRM not like '%Super Admin%' then raise;end if;v_denied:=true;end;
  if not v_denied then raise exception 'Seller could sign as LEOGO';end if;
  v_denied:=false;
  begin perform public.leogo_get_seller_agreement_signature(v_version,true);
  exception when others then if SQLERRM not like '%permission required%' then raise;end if;v_denied:=true;end;
  if not v_denied then raise exception 'Seller could access admin copy';end if;
  perform set_config('request.jwt.claim.sub',v_super::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_super,'role','authenticated')::text,true);
  perform public.leogo_admin_sign_seller_agreement(v_version,'Staging Test',v_png);
  v_data:=public.leogo_get_seller_agreement_signature(v_version,true);
  if not (v_data->>'signed')::boolean or v_data->>'signature_base64' is distinct from v_png or v_data->>'signed_at' is null then raise exception 'Admin signature missing';end if;
  v_denied:=false;
  begin perform public.leogo_admin_sign_seller_agreement(v_version,'Other signer',v_png);
  exception when others then if SQLERRM not like '%already countersigned%' then raise;end if;v_denied:=true;end;
  if not v_denied then raise exception 'Signature overwritten';end if;
  delete from public.leogo_partner_terms_acceptances where partner_type='seller' and version=v_version and user_id=v_seller;
  perform set_config('request.jwt.claim.sub',v_seller::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_seller,'role','authenticated')::text,true);
  v_data:=public.leogo_get_seller_agreement_signature(v_version,false);
  if coalesce((v_data->>'signed')::boolean,true) or v_data->>'signature_base64' is not null then raise exception 'Unaccepted seller accessed signature';end if;
  perform public.leogo_accept_partner_terms('seller',v_version);
  v_data:=public.leogo_get_seller_agreement_signature(v_version,false);
  if not (v_data->>'signed')::boolean or v_data->>'signature_base64' is distinct from v_png or v_data->>'accepted_at' is null then raise exception 'Accepted seller signature/evidence missing';end if;
  raise exception using errcode='P0002',message='intentional countersignature test rollback';
 exception when no_data_found then if SQLERRM<>'intentional countersignature test rollback' then raise;end if;end;
 if exists(select 1 from private.seller_agreement_countersignatures where version=v_version) then raise exception 'Signature fixture rollback failed';end if;
 if has_table_privilege('authenticated','private.seller_agreement_countersignatures','select') or has_table_privilege('anon','private.seller_agreement_countersignatures','select') or has_function_privilege('anon','public.leogo_admin_sign_seller_agreement(integer,text,text)','execute') or has_function_privilege('anon','public.leogo_get_seller_agreement_signature(integer,boolean)','execute') then raise exception 'Unexpected signature grants';end if;
end;
$test$;
