-- Add version-specific, structured formatting. Existing text/acceptance/signature rows stay unchanged.
alter table public.leogo_partner_terms add column if not exists formatting jsonb not null default '{}'::jsonb;

create or replace function private.valid_agreement_style(p_style jsonb)
returns boolean language sql immutable set search_path='' as $$
select coalesce(jsonb_typeof(p_style)='object'
 and (p_style - array['font','size','color','bold','italic','underline'])='{}'::jsonb
 and p_style->>'font' in ('helvetica','times','courier')
 and jsonb_typeof(p_style->'size')='number'
 and (p_style->>'size')~'^[0-9]{1,2}(\.[0-9])?$'
 and (p_style->>'size')::numeric between 8 and 22
 and p_style->>'color'~'^#[0-9A-Fa-f]{6}$'
 and jsonb_typeof(p_style->'bold')='boolean'
 and jsonb_typeof(p_style->'italic')='boolean'
 and jsonb_typeof(p_style->'underline')='boolean',false);
$$;
revoke all on function private.valid_agreement_style(jsonb) from public,anon,authenticated;

create or replace function public.leogo_admin_publish_formatted_partner_terms(p_partner_type text,p_terms text,p_formatting jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_version integer; v_line record; v_lines integer;
begin
 if auth.uid() is null or not coalesce(private.is_leogo_admin('settings.manage'),false) then raise exception 'Settings management permission required';end if;
 if p_partner_type not in ('seller','service_provider','transport','pickup_station','accommodation','cyber','premium')
 or length(btrim(coalesce(p_terms,''))) not between 40 and 30000 or length(p_terms)>30000 then raise exception 'Choose a valid partner type and provide terms (40–30000 characters)';end if;
 if p_formatting is null or jsonb_typeof(p_formatting)<>'object' or octet_length(p_formatting::text)>120000 then raise exception 'Invalid agreement formatting';end if;
 if p_formatting<>'{}'::jsonb then
  if (p_formatting-array['default','lines'])<>'{}'::jsonb or not private.valid_agreement_style(p_formatting->'default')
     or jsonb_typeof(p_formatting->'lines') is distinct from 'object' then raise exception 'Invalid agreement formatting';end if;
  v_lines:=array_length(string_to_array(p_terms,chr(10)),1);
  for v_line in select key,value from jsonb_each(p_formatting->'lines') loop
   if v_line.key !~ '^(0|[1-9][0-9]{0,4})$' then raise exception 'Invalid paragraph number';end if;
   if v_line.key::integer>=v_lines or not private.valid_agreement_style(v_line.value) then raise exception 'Invalid paragraph formatting';end if;
  end loop;
 end if;
 perform pg_advisory_xact_lock(hashtext('leogo_partner_terms:'||p_partner_type));
 select coalesce(max(version),0)+1 into v_version from public.leogo_partner_terms where partner_type=p_partner_type;
 insert into public.leogo_partner_terms(partner_type,version,terms_text,formatting,updated_by)
 values(p_partner_type,v_version,p_terms,p_formatting,auth.uid());
 return jsonb_build_object('ok',true,'version',v_version);
end;
$$;
revoke all on function public.leogo_admin_publish_formatted_partner_terms(text,text,jsonb) from public,anon;
grant execute on function public.leogo_admin_publish_formatted_partner_terms(text,text,jsonb) to authenticated;

create or replace function public.leogo_get_partner_terms(p_partner_type text)
returns jsonb language sql stable security definer set search_path='' as $$
select (select jsonb_build_object('partner_type',t.partner_type,'version',t.version,'terms_text',t.terms_text,'effective_at',t.effective_at,
 'formatting',t.formatting,'accepted',exists(select 1 from public.leogo_partner_terms_acceptances a
 where a.partner_type=t.partner_type and a.version=t.version and a.user_id=auth.uid()))
 from public.leogo_partner_terms t where t.partner_type=p_partner_type order by t.version desc limit 1)
where auth.uid() is not null;
$$;
revoke all on function public.leogo_get_partner_terms(text) from public,anon;
grant execute on function public.leogo_get_partner_terms(text) to authenticated;
