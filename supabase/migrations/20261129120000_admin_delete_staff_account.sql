create or replace function public.admin_delete_staff_account(
  p_user_id uuid,
  p_account_kind text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_before jsonb;
  v_after jsonb;
  v_role text;
begin
  if not private.is_leogo_super_admin() then
    raise exception 'Super Admin access required';
  end if;

  if p_user_id is null or p_user_id = (select auth.uid()) then
    raise exception 'This staff account cannot be deleted from this action';
  end if;

  if p_account_kind = 'admin_staff' then
    select to_jsonb(a), a.role
      into v_before, v_role
    from public.admin_users a
    where a.user_id = p_user_id
    for update;

    if v_before is null then
      raise exception 'Admin staff account not found';
    end if;
    if v_role = 'super_admin' then
      raise exception 'Super Admin accounts are protected';
    end if;
    if v_before->>'status' = 'deleted' then
      raise exception 'Staff account is already deleted';
    end if;

    update public.admin_users
    set status = 'deleted',
        updated_at = now()
    where user_id = p_user_id;

    select to_jsonb(a)
      into v_after
    from public.admin_users a
    where a.user_id = p_user_id;

  elsif p_account_kind = 'rider' then
    select to_jsonb(s)
      into v_before
    from public.leogo_staff s
    where s.user_id = p_user_id
      and s.staff_role = 'rider'
    for update;

    if v_before is null then
      raise exception 'Rider account not found';
    end if;
    if v_before->>'status' = 'deleted' then
      raise exception 'Staff account is already deleted';
    end if;

    update public.leogo_staff
    set status = 'deleted',
        availability_status = 'off_duty',
        updated_at = now()
    where user_id = p_user_id
      and staff_role = 'rider';

    select to_jsonb(s)
      into v_after
    from public.leogo_staff s
    where s.user_id = p_user_id
      and s.staff_role = 'rider';
  else
    raise exception 'Unsupported staff account type';
  end if;

  perform private.write_admin_audit(
    'staff.account.deleted',
    p_account_kind,
    p_user_id::text,
    v_before,
    v_after,
    jsonb_build_object(
      'access_revoked', true,
      'history_retained', true
    )
  );

  return jsonb_build_object(
    'ok', true,
    'user_id', p_user_id,
    'account_kind', p_account_kind,
    'status', 'deleted',
    'history_retained', true
  );
end
$function$;

revoke all on function public.admin_delete_staff_account(uuid, text) from public;
grant execute on function public.admin_delete_staff_account(uuid, text) to authenticated;
