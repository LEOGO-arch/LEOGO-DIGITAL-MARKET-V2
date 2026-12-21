-- Additive migration: no changes to existing SMTP credentials, triggers or queued jobs.
alter table public.email_notification_settings
  add column if not exists official_sender_routes text[] not null default '{}'::text[]
  check (official_sender_routes <@ array['notification','noreply','support','marketing']::text[]);
alter table public.order_email_outbox
  add column if not exists attempted_sender_email text,
  add column if not exists attempted_provider text;

create or replace function public.admin_get_official_email_routes()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
begin
  if (select auth.uid()) is null or not coalesce(private.is_leogo_admin('settings.manage'),false) then
    raise exception 'Admin access required';
  end if;
  return jsonb_build_object(
    'selected',coalesce((select official_sender_routes from public.email_notification_settings where id=1),'{}'::text[]),
    'official_sent',(select count(*) from public.order_email_outbox where status='sent' and attempted_provider='truehost_smtp'),
    'official_failed',(select count(*) from public.order_email_outbox where status='failed' and attempted_provider='truehost_smtp')
  );
end;
$$;
revoke all on function public.admin_get_official_email_routes() from public,anon,authenticated;
grant execute on function public.admin_get_official_email_routes() to authenticated;

create or replace function public.admin_save_official_email_routes(p_routes text[])
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_routes text[];
begin
  if (select auth.uid()) is null or not coalesce(private.is_leogo_admin('settings.manage'),false) then
    raise exception 'Admin access required';
  end if;
  if p_routes is null or array_position(p_routes,null) is not null
      or not (p_routes <@ array['notification','noreply','support','marketing']::text[]) then
    raise exception 'Invalid email route';
  end if;
  select coalesce(array_agg(distinct r order by r),'{}'::text[]) into v_routes from unnest(p_routes) r;
  update public.email_notification_settings set official_sender_routes=v_routes,
    updated_at=now(),updated_by=(select auth.uid()) where id=1;
  if not found then raise exception 'Email settings unavailable'; end if;
  perform private.write_admin_audit('email_notifications.official_routes_updated','email_notification_settings','1',
    null,jsonb_build_object('official_sender_routes',v_routes),'{}'::jsonb);
  return public.admin_get_official_email_routes();
end;
$$;
revoke all on function public.admin_save_official_email_routes(text[]) from public,anon,authenticated;
grant execute on function public.admin_save_official_email_routes(text[]) to authenticated;
