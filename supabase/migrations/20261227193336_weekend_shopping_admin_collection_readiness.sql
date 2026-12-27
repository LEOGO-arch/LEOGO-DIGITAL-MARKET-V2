-- Weekend Shopping live operating controls. Collection starts CLOSED; Super Admin must select
-- the actual receiving Till and enable. Existing payment review/refunds remain available when paused.
alter table public.payment_account_assignments drop constraint payment_account_assignments_function_code_check;
alter table public.payment_account_assignments add constraint payment_account_assignments_function_code_check check(function_code in(
 'wallet_sacco_deposits','savings_challenge','loan_repayment','marketplace_orders','lipa_pole_pole','premium_payments','accommodation_payments','service_payments','transport_payments','cyber_orders','other_revenue','vacant_house_viewing','weekend_shopping'));
create table private.weekend_collection_control (
 id boolean primary key default true check(id), collections_enabled boolean not null default false,
 changed_at timestamptz not null default now(), changed_by uuid references auth.users(id)
);
insert into private.weekend_collection_control(id) values(true);
alter table private.weekend_collection_control enable row level security;
revoke all on private.weekend_collection_control from public,anon,authenticated;
alter table public.weekend_shopping_payments add column receiving_account_id uuid references public.payment_accounts(id);

create or replace function private.weekend_reviewer_count()
returns bigint language sql stable security definer set search_path='' as $$
 select count(*) from public.admin_users where status='active' and (role in('super_admin','admin') or 'settlements.read'=any(permissions));
$$;
create or replace function private.weekend_can_collect()
returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select collections_enabled from private.weekend_collection_control where id),false)
 and private.weekend_reviewer_count()>=2
 and exists(select 1 from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id
 where a.function_code='weekend_shopping' and p.status='active' and p.account_type='mpesa_till' and btrim(coalesce(p.till_number,''))~'^[0-9]{5,12}$');
$$;
create or replace function public.public_weekend_shopping_available()
returns boolean language sql stable security definer set search_path='' as $$ select private.weekend_can_collect() $$;
create or replace function public.customer_weekend_shopping_access()
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and (private.weekend_can_collect() or exists(select 1 from public.weekend_shopping_plans where customer_id=auth.uid()));
$$;

-- Client receives only the assigned, currently active Till instructions. No alternative payment route.
create or replace function public.customer_weekend_payment_destination()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('function_code',a.function_code,'display_name',p.display_name,'account_type',p.account_type,'business_name',p.business_name,
 'account_name',p.account_name,'till_number',p.till_number,'instructions',p.instructions)
 from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id
 where auth.uid() is not null and private.weekend_can_collect() and a.function_code='weekend_shopping' and p.status='active' and p.account_type='mpesa_till'
 limit 1;
$$;

create or replace function public.admin_weekend_collection_state()
returns jsonb language sql stable security definer set search_path='' as $$
 select case when auth.uid() is not null and (private.is_leogo_admin('payments.manage') or private.is_leogo_admin('settlements.read') or private.is_leogo_admin('orders.read')) then
 jsonb_build_object('enabled',c.collections_enabled,'available',private.weekend_can_collect(),'reviewer_count',private.weekend_reviewer_count(),
 'assigned_account_id',(select account_id from public.payment_account_assignments where function_code='weekend_shopping'),
 'recommended_account_id',(select account_id from public.payment_account_assignments where function_code='marketplace_orders'),
 'can_manage',private.is_leogo_super_admin(),'changed_at',c.changed_at) else null end
 from private.weekend_collection_control c where c.id;
$$;

create or replace function public.admin_set_weekend_collections(p_enabled boolean,p_account_id uuid default null,p_receiver_confirmed boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare before_row jsonb; after_row jsonb;old_account uuid;
begin
 if auth.uid() is null or not private.is_leogo_super_admin() or p_enabled is null then raise exception 'Super Admin permission required';end if;
 select to_jsonb(c) into before_row from private.weekend_collection_control c where c.id for update;
 if p_enabled then
  if not p_receiver_confirmed or private.weekend_reviewer_count()<2 then raise exception 'Verify the receiving Till and two independent finance reviewers first';end if;
  if not exists(select 1 from public.payment_accounts where id=p_account_id and status='active' and account_type='mpesa_till' and btrim(coalesce(till_number,''))~'^[0-9]{5,12}$') then raise exception 'Choose a valid active authorized Till';end if;
  select account_id into old_account from public.payment_account_assignments where function_code='weekend_shopping';
  if old_account is distinct from p_account_id then
   if exists(select 1 from public.weekend_shopping_cycles where status in('funding','funded','release_ready')) then raise exception 'Resolve open Weekend Shopping plans before changing the receiving Till';end if;
   perform public.admin_assign_payment_account('weekend_shopping',p_account_id);
  end if;
 end if;
 update private.weekend_collection_control set collections_enabled=p_enabled,changed_at=now(),changed_by=auth.uid() where id;
 if p_enabled and not private.weekend_can_collect() then raise exception 'Weekend Shopping receiving account or independent reviewer controls are not ready';end if;
 select to_jsonb(c) into after_row from private.weekend_collection_control c where c.id;
 perform private.write_admin_audit('weekend_shopping.collections_changed','weekend_shopping','collections',before_row,after_row);
 return public.admin_weekend_collection_state();
end $$;

-- Generic account settings cannot silently redirect an operating Weekend Shopping programme.
create or replace function private.weekend_guard_account_assignment()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if old.function_code='weekend_shopping' and (tg_op='DELETE' or new.account_id is distinct from old.account_id or new.function_code is distinct from old.function_code) then
   if (select collections_enabled from private.weekend_collection_control where id)
     or exists(select 1 from public.weekend_shopping_cycles where status in('funding','funded','release_ready')) then
     raise exception 'Pause and resolve open Weekend Shopping plans before changing this receiving account';
   end if;
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
create trigger weekend_guard_receiving_account before update or delete on public.payment_account_assignments
 for each row execute function private.weekend_guard_account_assignment();

create or replace function private.weekend_require_collection()
returns trigger language plpgsql security definer set search_path='' as $$
declare assigned uuid;
begin
 -- Lock the gate row so an enable/pause decision and a new collection cannot race.
 perform 1 from private.weekend_collection_control where id for share;
 if not private.weekend_can_collect() then raise exception 'Weekend Shopping collections are currently paused';end if;
 if tg_table_name='weekend_shopping_payments' then
  select account_id into assigned from public.payment_account_assignments where function_code='weekend_shopping';
  if assigned is null then raise exception 'Official Weekend Shopping receiving account is unavailable';end if;
  new.receiving_account_id:=assigned;
 end if;
 return new;
end $$;
create trigger weekend_require_collection_plan before insert on public.weekend_shopping_plans for each row execute function private.weekend_require_collection();
create trigger weekend_require_collection_cycle before insert on public.weekend_shopping_cycles for each row execute function private.weekend_require_collection();
create trigger weekend_require_collection_claim before insert on public.weekend_shopping_payments for each row execute function private.weekend_require_collection();

-- Verify what the customer was instructed to pay, not a potentially changed account assignment.
create or replace function public.admin_record_weekend_payment_evidence(p_payment_id uuid,p_account_id uuid,p_provider_reference text,p_received_amount numeric,p_received_at timestamptz,p_evidence_locator text)
returns void language plpgsql security definer set search_path='' as $$
declare w record;
begin
 if auth.uid() is null or not private.is_leogo_admin('settlements.read') then raise exception 'Finance permission required';end if;
 select * into w from public.weekend_shopping_payments where id=p_payment_id for update;
 if not found or w.status<>'pending' then raise exception 'Pending claim required';end if;
 if p_received_amount is distinct from w.amount_kes or private.marketplace_reference(p_provider_reference) is distinct from private.marketplace_reference(w.payment_reference) or p_received_at is null or p_received_at>now() then raise exception 'Evidence does not match payment claim';end if;
 if w.receiving_account_id is null then raise exception 'Legacy test claim has no receiving snapshot; reconcile separately';end if;
 if p_account_id is distinct from w.receiving_account_id then raise exception 'Verify the original receiving Till for this claim';end if;
 insert into private.weekend_payment_evidence(payment_id,account_id,provider_reference,received_amount_kes,received_at,evidence_locator,recorded_by)
 values(p_payment_id,p_account_id,private.marketplace_reference(p_provider_reference),p_received_amount,p_received_at,btrim(p_evidence_locator),auth.uid());
end $$;

CREATE OR REPLACE FUNCTION public.admin_list_weekend_payments()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select case when auth.uid() is null or not private.is_leogo_admin('settlements.read') then
  '[]'::jsonb else
  coalesce(jsonb_agg(jsonb_build_object(
    'payment_id',w.id,'cycle_id',w.cycle_id,'customer_id',w.customer_id,
    'reference',w.payment_reference,'amount_kes',w.amount_kes,'status',w.status,
    'submitted_at',w.created_at,'delivery_date',c.delivery_date,
    'target_kes',c.amount_due_kes,'verified_kes',c.verified_paid_kes,
    'cadence',p.cadence,'plan_id',p.id,'receiving_account_id',w.receiving_account_id,'receiving_name',a.display_name,'receiving_till',a.till_number
  ) order by w.created_at desc),'[]'::jsonb)
end
from public.weekend_shopping_payments w
join public.weekend_shopping_cycles c on c.id=w.cycle_id
join public.weekend_shopping_plans p on p.id=c.plan_id
left join public.payment_accounts a on a.id=w.receiving_account_id
where w.status='pending' and (select private.is_leogo_admin('settlements.read'))
$function$
;

-- Function entry points are enabled; database gate prevents collection until explicit Super Admin action.
-- Anonymous never receives transactional or private account access; owner RLS permits read-only plans.
revoke all on function private.weekend_reviewer_count(),private.weekend_can_collect(),private.weekend_guard_account_assignment(),private.weekend_require_collection() from public,anon,authenticated;
revoke all on function public.customer_weekend_shopping_access(),public.customer_weekend_payment_destination(),public.admin_weekend_collection_state(),public.admin_set_weekend_collections(boolean,uuid,boolean) from public,anon,authenticated;
grant execute on function public.public_weekend_shopping_available() to anon,authenticated;
grant execute on function public.customer_weekend_shopping_access(),public.customer_weekend_payment_destination(),public.admin_weekend_collection_state(),public.admin_set_weekend_collections(boolean,uuid,boolean) to authenticated;
grant execute on function public.customer_create_weekend_shopping_quoted(jsonb,date,text,text,text,text,text,text,text,text,uuid),
 public.customer_refresh_weekend_price(uuid),public.customer_submit_weekend_payment_v2(uuid,numeric,text,uuid),
 public.customer_generate_next_weekend_cycle(uuid),public.customer_release_weekend_order_v2(uuid,uuid),
 public.customer_cancel_weekend_cycle(uuid,text),public.customer_dispose_weekend_surplus(uuid,uuid),
 public.customer_weekend_surplus_status(),public.customer_weekend_reminders(),
 public.admin_refresh_weekend_price(uuid),public.admin_mark_weekend_release_ready_v2(uuid,uuid),
 public.admin_record_weekend_payment_evidence(uuid,uuid,text,numeric,timestamptz,text),
 public.admin_review_weekend_payment(uuid,boolean),public.admin_review_weekend_refund_v2(uuid,text,text,text,numeric,boolean),
 public.admin_list_weekend_payments(),public.admin_list_weekend_ready(),public.admin_list_weekend_refunds(),
 public.admin_weekend_shopping_reconciliation(),public.admin_weekend_receiving_accounts(),
 public.admin_plan_weekend_preparation(uuid,date,boolean,text),public.admin_assign_weekend_rider(uuid,uuid)
 to authenticated;
grant select on public.weekend_shopping_plans,public.weekend_shopping_cycles to authenticated;
revoke insert,update,delete on public.weekend_shopping_plans,public.weekend_shopping_cycles,public.weekend_shopping_items,public.weekend_shopping_payments,public.weekend_shopping_refunds from public,anon,authenticated;
revoke select on public.weekend_shopping_items from public,anon,authenticated;
-- Only the launch switch can assign an account; old legacy paths stay closed.
revoke execute on function public.admin_assign_weekend_receiving_account(uuid),public.customer_create_weekend_shopping(jsonb,date,text,text,text,text,text),public.customer_submit_weekend_payment(uuid,numeric,text),
 public.admin_mark_weekend_release_ready(uuid),public.customer_release_weekend_order(uuid),public.admin_review_weekend_refund(uuid,text,text,text) from public,anon,authenticated;
