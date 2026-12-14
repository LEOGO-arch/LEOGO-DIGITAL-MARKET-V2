create table private.customer_theme_schedule (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 80),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  enabled boolean not null default true,
  check (ends_at > starts_at),
  exclude using gist (tstzrange(starts_at,ends_at,'[)') with &&) where (enabled)
);
alter table private.customer_theme_schedule enable row level security;
revoke all on private.customer_theme_schedule from public,anon,authenticated;

create function public.get_scheduled_customer_theme()
returns jsonb language sql stable security definer set search_path=''
as $$
  select jsonb_build_object('name',name,'active',true)
  from private.customer_theme_schedule
  where enabled and tstzrange(starts_at,ends_at,'[)') @> now()
$$;

create function public.admin_customer_theme_schedule()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.is_leogo_admin('settings.manage') then raise exception 'Settings permission required' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(s) order by starts_at desc) from private.customer_theme_schedule s),'[]'::jsonb);
end $$;

create function public.admin_save_customer_theme_schedule(p_id uuid,p_name text,p_start timestamp,p_end timestamp,p_enabled boolean)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
  v_before private.customer_theme_schedule;
  v_after private.customer_theme_schedule;
begin
  if not private.is_leogo_admin('settings.manage') then raise exception 'Settings permission required' using errcode='42501'; end if;
  if p_name is null or length(btrim(p_name)) not between 1 and 80 or p_start is null or p_end is null or p_end<=p_start or p_enabled is null then
    raise exception 'Enter a theme name and an end time later than the start time';
  end if;
  if p_id is null then
    insert into private.customer_theme_schedule(name,starts_at,ends_at,enabled)
    values(btrim(p_name),p_start at time zone 'Africa/Nairobi',p_end at time zone 'Africa/Nairobi',p_enabled)
    returning * into v_after;
  else
    select * into v_before from private.customer_theme_schedule where id=p_id for update;
    if not found then raise exception 'Theme schedule not found'; end if;
    update private.customer_theme_schedule
    set name=btrim(p_name),starts_at=p_start at time zone 'Africa/Nairobi',
        ends_at=p_end at time zone 'Africa/Nairobi',enabled=p_enabled
    where id=p_id returning * into v_after;
  end if;
  perform private.write_admin_audit('settings.customer_theme.schedule_saved','customer_theme_schedule',v_after.id::text,
    case when p_id is null then null else to_jsonb(v_before) end,to_jsonb(v_after));
  return v_after.id;
exception when exclusion_violation then
  raise exception 'This schedule overlaps another enabled theme. Adjust its dates or pause the other theme.';
end $$;

revoke all on function public.get_scheduled_customer_theme() from public;
grant execute on function public.get_scheduled_customer_theme() to anon,authenticated;
revoke all on function public.admin_customer_theme_schedule(),
  public.admin_save_customer_theme_schedule(uuid,text,timestamp,timestamp,boolean) from public,anon;
grant execute on function public.admin_customer_theme_schedule(),
  public.admin_save_customer_theme_schedule(uuid,text,timestamp,timestamp,boolean) to authenticated;
