-- Rent Advance remains available only where its existing staging simulator exists.
alter table private.wallet_loan_simulation_offers alter column application_id drop not null;
alter table private.wallet_loan_simulation_offers
  add rent_application_id uuid unique references public.rent_installment_applications(id),
  add constraint loan_simulation_one_application check (num_nonnulls(application_id,rent_application_id)=1);

create function private.check_rent_advance_simulation(p_application uuid,p_amount numeric,p_note text)
returns public.rent_installment_applications
language plpgsql security definer set search_path='' as $$
declare a public.rent_installment_applications; v_count integer;
begin
 if to_regclass('public.rent_advance_simulations') is null then
   raise exception 'Rent Advance simulation is available in staging only';
 end if;
 select * into a from public.rent_installment_applications where id=p_application for update;
 if not found or a.status <> 'active' or a.landlord_verified_at is null
   or a.verified_account_snapshot is null or a.customer_accepted_at is null then
   raise exception 'An active accepted plan and verified landlord are required';
 end if;
 if not exists (select 1 from auth.users u where u.id=a.customer_id
   and u.created_at <= now()-interval '1 year') then
   raise exception 'Customer must have been a LEOGO member for at least one year';
 end if;
 if exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then
   raise exception 'Resolve landlord or location changes before simulation';
 end if;
 -- Two different rent periods with verified payments made by their due dates.
 select count(distinct c.schedule_id) into v_count
 from public.rent_payment_claims c
 join public.rent_payment_schedule s on s.id=c.schedule_id and s.application_id=c.application_id
 where c.application_id=a.id and c.status='verified' and s.category='rent' and c.paid_on<=s.due_on;
 if v_count < 2 then raise exception 'At least two different rent periods with on-time verified payments are required'; end if;
 -- A currently overdue, incompletely paid rent period is not good payment history.
 if exists(
   select 1 from public.rent_payment_schedule s
   left join public.rent_payment_claims c on c.schedule_id=s.id and c.status='verified'
   where s.application_id=a.id and s.category='rent' and s.due_on<current_date
   group by s.id,s.amount having coalesce(sum(c.amount),0)<s.amount
 ) then raise exception 'Outstanding overdue rent period prevents Rent Advance approval'; end if;
 if p_amount is null or p_amount<=0 or p_amount>a.monthly_rent then
   raise exception 'Staging simulated advance must be no greater than one month rent';
 end if;
 if length(trim(coalesce(p_note,''))) not between 15 and 1000 then
   raise exception 'Record a 15-1000 character eligibility assessment';
 end if;
 return a;
end;
$$;

create function public.rent_admin_issue_advance_simulation_offer(p_application uuid,p_amount numeric,p_note text,p_term_days integer)
returns uuid language plpgsql security definer set search_path='' as $$
declare a public.rent_installment_applications; offer_id uuid; ref text;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required'; end if;
 if p_amount is null or p_amount<>round(p_amount,2) or p_term_days is null or p_term_days not between 1 and 3650 then
   raise exception 'Provide a test amount in cents and a repayment period';
 end if;
 a:=private.check_rent_advance_simulation(p_application,p_amount,p_note);
 ref:='RENT-SIM-'||upper(left(replace(gen_random_uuid()::text,'-',''),12));
 insert into private.wallet_loan_simulation_offers(rent_application_id,user_id,snapshot,expires_at)
 values(a.id,a.customer_id,jsonb_build_object(
   'version','1.0-simulation','loan_type','rent_advance','loan_reference',ref,'simulation_only',true,
   'customer_name',a.full_name,'customer_phone',(select phone from public.customer_profiles where user_id=a.customer_id),
   'identity_type','ID or passport','identity_number',a.identity_number,
   'principal_kes',p_amount,'simulated_net_disbursement_kes',p_amount,'total_due_kes',p_amount,
   'interest_percent',0,'interest_method','Principal-only staging simulation','interest_kes',0,
   'processing_fee_percent',0,'processing_fee_kes',0,'grace_days',0,'overdue_penalty_percent',0,
   'term_days',p_term_days,'landlord_name',a.landlord_name,'eligibility_note',btrim(p_note),
   'approved_by',auth.uid(),'approved_at',now()
 ),now()+interval '7 days') returning id into offer_id;
 perform private.write_admin_audit('rent.advance.simulation.offer_issued','loan_simulation_offer',offer_id::text,null,null,
   jsonb_build_object('rent_application_id',a.id));
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(a.customer_id,'wallet_loan','Rent Advance simulation offer ready','Review the test offer in your Wallet. No payment will be sent.',
   'rent_installment_application',a.id,'rent_advance_simulation_offer_'||offer_id::text,'wallet',jsonb_build_object('offer_id',offer_id));
 return offer_id;
end;
$$;

create function private.guard_rent_advance_simulation_start()
returns trigger language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_simulation_offers;
begin
 if new.kind='start' then
   select * into o from private.wallet_loan_simulation_offers where id=new.offer_id;
   if o.rent_application_id is not null then
     perform private.check_rent_advance_simulation(o.rent_application_id,(o.snapshot->>'principal_kes')::numeric,o.snapshot->>'eligibility_note');
   end if;
 end if;
 return new;
end;
$$;
create trigger guard_rent_advance_simulation_start before insert on private.wallet_loan_simulation_events
for each row execute function private.guard_rent_advance_simulation_start();

-- Keep the old staging entry point available only to trusted database operators.
do $$
begin
 if to_regprocedure('public.rent_admin_simulate_advance(uuid,numeric,text)') is not null then
   revoke execute on function public.rent_admin_simulate_advance(uuid,numeric,text) from public,anon,authenticated;
 end if;
end;
$$;

create table private.wallet_loan_simulation_clearances (
 offer_id uuid primary key references private.wallet_loan_simulation_offers(id),
 collateral_id uuid not null references public.wallet_loan_asset_collateral(id),
 authorized_by uuid not null references auth.users(id),
 authorized_at timestamptz not null default clock_timestamp()
);
alter table private.wallet_loan_simulation_clearances enable row level security;
revoke all on private.wallet_loan_simulation_clearances from public,anon,authenticated;

create function public.admin_authorize_simulated_loan_asset_clearance(p_offer_id uuid)
returns timestamptz language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_simulation_offers; collateral uuid; issued timestamptz;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required'; end if;
 select * into o from private.wallet_loan_simulation_offers where id=p_offer_id for update;
 if not found or o.snapshot->>'loan_type' is distinct from 'asset_secured' or o.decision is distinct from 'accepted' then
   raise exception 'An accepted Asset Loan simulation is required';
 end if;
 select authorized_at into issued from private.wallet_loan_simulation_clearances where offer_id=o.id;
 if found then return issued; end if;
 if not exists(select 1 from private.wallet_loan_simulation_events where offer_id=o.id and kind='start')
    or (select coalesce(sum(amount_kes),0) from private.wallet_loan_simulation_events where offer_id=o.id and kind='repayment')
       is distinct from (o.snapshot->>'total_due_kes')::numeric then
   raise exception 'Settle the full simulation balance before clearance';
 end if;
 select id into collateral from public.wallet_loan_asset_collateral
 where application_id=o.application_id and user_id=o.user_id and custody_status='stored' and inspection_value_kes is not null for update;
 if collateral is null then raise exception 'Inspected collateral in custody is required'; end if;
 insert into private.wallet_loan_simulation_clearances(offer_id,collateral_id,authorized_by)
 values(o.id,collateral,auth.uid()) returning authorized_at into issued;
 perform private.write_admin_audit('loan.simulation.asset_clearance','loan_simulation_offer',o.id::text,null,null,
    jsonb_build_object('collateral_id',collateral,'simulation_only',true));
 return issued;
end;
$$;

revoke all on function private.check_rent_advance_simulation(uuid,numeric,text),private.guard_rent_advance_simulation_start() from public,anon,authenticated;
revoke all on function public.rent_admin_issue_advance_simulation_offer(uuid,numeric,text,integer),public.admin_authorize_simulated_loan_asset_clearance(uuid) from public,anon;
grant execute on function public.rent_admin_issue_advance_simulation_offer(uuid,numeric,text,integer),public.admin_authorize_simulated_loan_asset_clearance(uuid) to authenticated;
