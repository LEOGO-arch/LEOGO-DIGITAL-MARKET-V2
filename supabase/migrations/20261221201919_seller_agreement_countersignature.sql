-- Version-bound LEOGO visual countersignature; no automatic application or backdating.
create table if not exists private.seller_agreement_countersignatures (
  partner_type text not null default 'seller' check(partner_type='seller'),
  version integer not null,
  signature_png bytea not null check(octet_length(signature_png) between 32 and 200000),
  signer_name text not null check(char_length(btrim(signer_name)) between 2 and 100),
  signed_by uuid not null,
  signed_at timestamptz not null default now(),
  primary key(partner_type,version),
  foreign key(partner_type,version) references public.leogo_partner_terms(partner_type,version)
);
alter table private.seller_agreement_countersignatures enable row level security;
revoke all on private.seller_agreement_countersignatures from public,anon,authenticated;

create or replace function public.leogo_admin_sign_seller_agreement(p_version integer,p_signer_name text,p_signature_base64 text)
returns jsonb language plpgsql security definer set search_path='' as $function$
declare
  v_png bytea;
  v_signed_at timestamptz;
begin
  if auth.uid() is null or not exists(select 1 from public.admin_users where user_id=auth.uid() and status='active' and role='super_admin') then
    raise exception 'Only an active Super Admin may countersign an agreement';
  end if;
  if char_length(btrim(coalesce(p_signer_name,''))) not between 2 and 100 or p_signer_name ~ '[[:cntrl:]]' then
    raise exception 'Enter the authorized signer name';
  end if;
  if p_signature_base64 is null or length(p_signature_base64)>266668 or p_signature_base64 !~ '^[A-Za-z0-9+/]+={0,2}$' then
    raise exception 'Provide a PNG signature under 200 KB';
  end if;
  v_png:=decode(p_signature_base64,'base64');
  if octet_length(v_png) not between 32 and 200000 or substring(v_png from 1 for 8)<>decode('89504e470d0a1a0a','hex')
     or substring(v_png from 13 for 4)<>decode('49484452','hex') then
    raise exception 'Invalid PNG signature';
  end if;
  perform pg_advisory_xact_lock(hashtext('leogo_partner_terms:seller'));
  if p_version is null or p_version is distinct from (select max(version) from public.leogo_partner_terms where partner_type='seller') then
    raise exception 'Agreement updated; reload and review the latest version before signing';
  end if;
  insert into private.seller_agreement_countersignatures(partner_type,version,signature_png,signer_name,signed_by)
  values('seller',p_version,v_png,btrim(p_signer_name),auth.uid())
  on conflict(partner_type,version) do nothing
  returning signed_at into v_signed_at;
  if v_signed_at is null then raise exception 'This version is already countersigned; publish a new version to change the signature'; end if;
  return jsonb_build_object('version',p_version,'signed_at',v_signed_at);
end;
$function$;
revoke all on function public.leogo_admin_sign_seller_agreement(integer,text,text) from public,anon;
grant execute on function public.leogo_admin_sign_seller_agreement(integer,text,text) to authenticated;

create or replace function public.leogo_get_seller_agreement_signature(p_version integer,p_admin_copy boolean default false)
returns jsonb language plpgsql stable security definer set search_path='' as $function$
declare
  v_admin boolean;
  v_can_sign boolean;
  v_accepted_at timestamptz;
  v_seller_name text;
  v_signature private.seller_agreement_countersignatures%rowtype;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  v_admin:=coalesce(p_admin_copy,false) and coalesce(private.is_leogo_admin('settings.manage'),false);
  if coalesce(p_admin_copy,false) and not v_admin then raise exception 'Settings management permission required';end if;
  v_can_sign:=exists(select 1 from public.admin_users where user_id=auth.uid() and status='active' and role='super_admin');
  if not v_admin then
    select business_name into v_seller_name from public.seller_accounts where user_id=auth.uid();
    if not found then raise exception 'Seller account required'; end if;
    select accepted_at into v_accepted_at from public.leogo_partner_terms_acceptances
      where partner_type='seller' and version=p_version and user_id=auth.uid();
  end if;
  if v_admin or v_accepted_at is not null then
    select * into v_signature from private.seller_agreement_countersignatures where partner_type='seller' and version=p_version;
  end if;
  return jsonb_build_object('version',p_version,'can_sign',v_can_sign,'signed',v_signature.version is not null,
    'signer_name',v_signature.signer_name,'signed_at',v_signature.signed_at,
    'signature_base64',case when v_signature.version is not null then replace(encode(v_signature.signature_png,'base64'),chr(10),'') end,
    'accepted_at',v_accepted_at,'seller_name',v_seller_name);
end;
$function$;
revoke all on function public.leogo_get_seller_agreement_signature(integer,boolean) from public,anon;
grant execute on function public.leogo_get_seller_agreement_signature(integer,boolean) to authenticated;
