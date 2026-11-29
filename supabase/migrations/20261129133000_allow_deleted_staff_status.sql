-- Soft-deleted staff records remain available for audit/history while access checks
-- continue to require status = 'active'.
alter table public.admin_users
  drop constraint if exists admin_users_status_check;
alter table public.admin_users
  add constraint admin_users_status_check
  check (status in ('active', 'suspended', 'deleted'));

alter table public.leogo_staff
  drop constraint if exists leogo_staff_status_check;
alter table public.leogo_staff
  add constraint leogo_staff_status_check
  check (status in ('active', 'inactive', 'suspended', 'deleted'));
