
alter table private.wallet_loan_live_offers add column if not exists cancelled_at timestamptz;
alter table private.wallet_loan_live_offers add column if not exists cancel_reason text;
create or replace function public.admin_cancel_wallet_loan_live_offer(p_offer_id uuid,p_reason text) returns timestamptz
language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_live_offers; v_reason text:=btrim(coalesce(p_reason,''));
begin
 if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required';end if;
 if char_length(v_reason) not between 5 and 500 then raise exception 'Enter a clear customer-facing reason';end if;
 select * into o from private.wallet_loan_live_offers where id=p_offer_id for update;
 if not found or o.loan_id is not null then raise exception 'Only undisbursed offers may be withdrawn';end if;
 if o.cancelled_at is not null then return o.cancelled_at;end if;
 update private.wallet_loan_live_offers set cancelled_at=now(),cancel_reason=v_reason where id=o.id;
 update public.wallet_loan_asset_collateral set custody_status='return_required',release_authorized_at=now(),updated_at=now()
 where application_id=o.application_id and custody_status in ('received','stored');
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(o.user_id,'wallet_loan','Loan offer withdrawn','Your undisbursed loan offer has been withdrawn. Reason: '||v_reason,
 'wallet_loan_application',o.application_id,'wallet_loan_offer_withdrawn_'||o.id::text,'wallet','{}'::jsonb) on conflict do nothing;
 perform private.write_admin_audit('loan.live.offer_withdrawn','wallet_loan_offer',o.id::text,null,null,jsonb_build_object('reason',v_reason));
 return now();
end $$;
revoke all on function public.admin_cancel_wallet_loan_live_offer(uuid,text) from public,anon;
grant execute on function public.admin_cancel_wallet_loan_live_offer(uuid,text) to authenticated;
CREATE OR REPLACE FUNCTION public.admin_disburse_wallet_loan_live_offer(p_offer_id uuid, p_confirmed boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o private.wallet_loan_live_offers; a public.wallet_loan_applications; c private.loan_launch_control;
 s public.wallet_loan_settings; f private.loan_funding_receipts; v_id uuid; v_principal numeric; v_total numeric;
 v_term integer; v_grace integer; v_due date; v_collateral uuid; v_type text;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_confirmed is distinct from true then raise exception 'Verify identity, accepted terms and allocated partner funds before disbursement';end if;
 select * into o from private.wallet_loan_live_offers where id=p_offer_id for update;
 if not found or o.decision is distinct from 'accepted' or o.cancelled_at is not null then raise exception 'An accepted live offer is required';end if;
 if o.loan_id is not null then return o.loan_id;end if;
 perform pg_advisory_xact_lock(hashtextextended(o.user_id::text,99251));
 select * into a from public.wallet_loan_applications where id=o.application_id for update;
 select * into s from public.wallet_loan_settings where id=1 for share;
 perform pg_advisory_xact_lock(627243128,1);
 select * into c from private.loan_launch_control where id=1 for update;
 v_type:=a.loan_type;
 if a.operating_mode<>'live' or a.application_status<>'approved' or o.expires_at<=now()
 or not private.loan_live_ready(v_type) or o.agreement_reference is distinct from c.agreement_reference
 or (v_type='savings_history' and not s.applications_enabled) or (v_type='asset_secured' and not s.asset_applications_enabled)
 or o.terms#>>'{master_terms,id}' is distinct from private.loan_latest_term('master')::text
 or o.terms#>>'{product_terms,id}' is distinct from private.loan_latest_term(v_type)::text then
  raise exception 'Loan service or accepted offer unavailable';end if;
 if not exists(select 1 from public.wallet_accounts where user_id=o.user_id and account_status='active') then raise exception 'Customer wallet is not active';end if;
 if exists(select 1 from public.wallet_loans where user_id=o.user_id and status in ('active','overdue')) then raise exception 'Customer already has an active loan';end if;
 perform private.assert_live_loan_identity(a);
 v_principal:=(o.snapshot->>'principal_kes')::numeric;v_total:=(o.snapshot->>'total_due_kes')::numeric;
 v_term:=(o.snapshot->>'term_days')::integer;v_grace:=(o.snapshot->>'grace_days')::integer;
 if v_type='asset_secured' then
  select id into v_collateral from public.wallet_loan_asset_collateral
   where application_id=a.id and custody_status='stored'
   and inspection_value_kes*coalesce(a.asset_ltv_percent_snapshot,s.asset_loan_to_value_percent)/100>=v_principal for update;
  if v_collateral is null then raise exception 'Stored inspected collateral is required';end if;
 end if;
 select * into f from private.loan_funding_receipts where agreement_reference=c.agreement_reference
 and amount_kes-allocated_kes>=v_principal order by verified_at,id limit 1 for update;
 if not found then raise exception 'No sufficiently funded verified receipt; do not disburse';end if;
 v_due:=(now() at time zone 'Africa/Nairobi')::date+v_term;
 insert into public.wallet_loans(loan_reference,application_id,user_id,principal_kes,interest_percent,interest_kes,
 processing_fee_percent,processing_fee_kes,overdue_penalty_percent,total_due_kes,outstanding_kes,term_days,approved_at,
 disbursed_at,due_date,grace_until,approved_by,loan_type,collateral_id,recovery_after_overdue_days)
 values(o.snapshot->>'loan_reference',a.id,o.user_id,v_principal,(o.snapshot->>'interest_percent')::numeric,
 (o.snapshot->>'interest_kes')::numeric,(o.snapshot->>'processing_fee_percent')::numeric,(o.snapshot->>'processing_fee_kes')::numeric,
 (o.snapshot->>'overdue_penalty_percent')::numeric,v_total,v_total,v_term,a.approved_at,now(),v_due,v_due+v_grace,
 a.reviewed_by,v_type,v_collateral,coalesce(a.recovery_after_overdue_days_snapshot,0)) returning id into v_id;
 if v_collateral is not null then
  update public.wallet_loan_asset_collateral set loan_id=v_id,updated_at=now() where id=v_collateral and application_id=a.id;
 end if;
 update private.loan_funding_receipts set allocated_kes=allocated_kes+v_principal where id=f.id;
 insert into private.wallet_loan_funding_allocations(loan_id,receipt_id,amount_kes,authorized_by) values(v_id,f.id,v_principal,auth.uid());
 update private.wallet_loan_live_offers set loan_id=v_id,disbursed_at=now() where id=o.id;
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,loan_id,external_reference,description)
 values(o.user_id,'loan_disbursement','credit',v_principal,v_id,o.snapshot->>'loan_reference','Funded loan disbursement');
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(o.user_id,'wallet_loan','Loan disbursed','Your approved loan of KSh '||v_principal::text||' has been credited to your LEOGO Wallet.',
 'wallet_loan',v_id,'wallet_loan_disbursed_'||v_id::text,'wallet',jsonb_build_object('loan_id',v_id,'amount_kes',v_principal));
 perform private.write_admin_audit('loan.live.disbursed','wallet_loan',v_id::text,null,null,jsonb_build_object('amount_kes',v_principal,'funding_receipt_id',f.id,'offer_id',o.id));
 return v_id;
end $function$
;
CREATE OR REPLACE FUNCTION public.customer_decide_wallet_loan_live_offer(p_offer_id uuid, p_decision text)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o private.wallet_loan_live_offers; s public.wallet_loan_settings; v_type text;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 if p_decision is null or p_decision not in ('accepted','declined') then raise exception 'Choose accept or decline';end if;
 select * into o from private.wallet_loan_live_offers where id=p_offer_id and user_id=auth.uid() for update;
 if not found or o.loan_id is not null or o.cancelled_at is not null then raise exception 'Open offer not found';end if;
 if o.decision=p_decision then return o.decided_at;end if;
 if o.decision is not null or o.expires_at<=now() then raise exception 'Offer already decided or expired';end if;
 v_type:=o.snapshot->>'loan_type';
 select * into s from public.wallet_loan_settings where id=1 for share;
 perform pg_advisory_xact_lock(627243128,1);
 perform 1 from private.loan_launch_control where id=1 for share;
 if p_decision='accepted' and (not private.loan_live_ready(v_type)
  or (v_type='savings_history' and not s.applications_enabled) or (v_type='asset_secured' and not s.asset_applications_enabled)
  or o.terms#>>'{master_terms,id}' is distinct from private.loan_latest_term('master')::text
  or o.terms#>>'{product_terms,id}' is distinct from private.loan_latest_term(v_type)::text
  or o.agreement_reference is distinct from (select agreement_reference from private.loan_launch_control where id=1)) then
  raise exception 'The loan offer is not currently available. Please contact LEOGO customer care';
 end if;
 update private.wallet_loan_live_offers set decision=p_decision,decided_at=now() where id=o.id;
 if p_decision='declined' and v_type='asset_secured' then
   update public.wallet_loan_asset_collateral set custody_status='return_required',release_authorized_at=now(),updated_at=now()
   where application_id=o.application_id and custody_status in ('received','stored');
 end if;
 return now();
end $function$
;
CREATE OR REPLACE FUNCTION private.guard_loan_application_mode()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c private.loan_launch_control; s public.wallet_loan_settings;
begin
 if tg_op='UPDATE' then
  if new.operating_mode is distinct from old.operating_mode then raise exception 'Loan operating mode is immutable';end if;return new;
 end if;
 select * into s from public.wallet_loan_settings where id=1 for share;
 select * into c from private.loan_launch_control where id=1 for share;
 if c.mode='closed' or (new.loan_type='savings_history' and not s.applications_enabled)
 or (new.loan_type='asset_secured' and not s.asset_applications_enabled) or (c.mode='live' and not private.loan_live_ready(new.loan_type)) then
  raise exception 'Loan service currently not available';
 end if;
 new.operating_mode:=c.mode;
 if c.mode='live' and (new.application_master_terms_id is distinct from c.master_terms_id
 or new.application_product_terms_id is distinct from (case new.loan_type when 'savings_history' then c.savings_terms_id else c.asset_terms_id end)) then
  raise exception 'Review and accept the current published agreement';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(new.user_id::text,99251));
 if exists(select 1 from private.wallet_loan_live_offers o where o.user_id=new.user_id and o.loan_id is null and o.cancelled_at is null
 and o.decision is distinct from 'declined' and o.expires_at>now()) then raise exception 'Resolve your current loan offer first';end if;
 return new;
end $function$
;
CREATE OR REPLACE FUNCTION public.admin_get_loan_launch_control()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c private.loan_launch_control; f numeric;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 select * into c from private.loan_launch_control where id=1;
 select coalesce(sum(amount_kes-allocated_kes),0) into f from private.loan_funding_receipts where agreement_reference=c.agreement_reference;
 return to_jsonb(c)||jsonb_build_object('unallocated_kes',f,'funding_receipts',(select coalesce(jsonb_agg(jsonb_build_object('agreement_reference',agreement_reference,'receipt_reference',receipt_reference,'amount_kes',amount_kes,'allocated_kes',allocated_kes) order by verified_at desc),'[]'::jsonb) from private.loan_funding_receipts),
 'latest_master_terms_id',private.loan_latest_term('master'),'latest_savings_terms_id',private.loan_latest_term('savings_history'),
 'latest_asset_terms_id',private.loan_latest_term('asset_secured'),'savings_ready',private.loan_live_ready('savings_history'),'asset_ready',private.loan_live_ready('asset_secured'));
end $function$
;
CREATE OR REPLACE FUNCTION public.customer_list_wallet_loan_live_offers()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 return coalesce((select jsonb_agg((to_jsonb(o)-'agreement_reference'-'user_id'-'terms')||jsonb_build_object('snapshot',(o.snapshot-'approved_by')||o.terms,
 'started_at',o.disbursed_at,'remaining_kes',l.outstanding_kes,'due_date',l.due_date) order by o.issued_at desc)
 from private.wallet_loan_live_offers o left join public.wallet_loans l on l.id=o.loan_id where o.user_id=auth.uid()),'[]'::jsonb);
end $function$
;
CREATE OR REPLACE FUNCTION public.get_my_wallet_loan_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_eligibility jsonb;
  v_apps jsonb;
  v_loans jsonb;
  v_repayments jsonb;
  v_assets jsonb;
  v_destination jsonb;
  v_settings jsonb;
  v_operating jsonb;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  perform private.refresh_wallet_loan_statuses();
  v_eligibility:=private.wallet_loan_eligibility(v_uid);

  select jsonb_build_object(
    'saving_applications_enabled',applications_enabled,
    'asset_applications_enabled',asset_applications_enabled,
    'asset_max_loan_amount_kes',asset_max_loan_amount_kes,
    'asset_loan_to_value_percent',asset_loan_to_value_percent,
    'asset_interest_percent',asset_interest_percent,
    'asset_processing_fee_percent',asset_processing_fee_percent,
    'asset_default_term_days',asset_default_term_days,
    'asset_grace_days',asset_grace_days,
    'asset_recovery_after_overdue_days',asset_recovery_after_overdue_days
  ) into v_settings from public.wallet_loan_settings where id=1;

  select coalesce(jsonb_agg(
    (to_jsonb(a)-'identity_front_path'-'identity_back_path'-'applicant_passport_photo_path') order by a.submitted_at desc
  ),'[]'::jsonb) into v_apps
  from public.wallet_loan_applications a where a.user_id=v_uid;

  select coalesce(jsonb_agg(
    to_jsonb(l)||jsonb_build_object('repayment_progress_percent',
      case when l.total_due_kes<=0 then 100 else round((l.amount_repaid_kes/l.total_due_kes)*100,1) end)
    order by l.created_at desc
  ),'[]'::jsonb) into v_loans
  from public.wallet_loans l where l.user_id=v_uid;

  select coalesce(jsonb_agg(to_jsonb(r) order by r.submitted_at desc),'[]'::jsonb) into v_repayments
  from public.wallet_loan_repayment_requests r where r.user_id=v_uid;

  select coalesce(jsonb_agg(
    (to_jsonb(c)-'asset_photo_paths'-'ownership_proof_path'-'received_photo_paths'-'inspection_photo_paths'-'release_photo_path')
    ||jsonb_build_object(
      'pickup_station_name',s.station_name,
      'pickup_station_location',concat_ws(', ',s.address_line,s.town,s.sub_county,s.county),
      'pickup_station_phone',s.contact_phone,
      'pickup_station_hours',s.operating_hours
    )
    order by c.created_at desc
  ),'[]'::jsonb) into v_assets
  from public.wallet_loan_asset_collateral c
  join public.pickup_stations s on s.id=c.pickup_station_id
  where c.user_id=v_uid;

  select jsonb_build_object(
    'display_name',p.display_name,'account_type',p.account_type,'business_name',p.business_name,
    'account_name',p.account_name,'till_number',p.till_number,'paybill_number',p.paybill_number,
    'account_number',p.account_number,'bank_name',p.bank_name,'branch',p.branch,'instructions',p.instructions
  ) into v_destination
  from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id
  where a.function_code='loan_repayment' and p.status='active' limit 1;

  v_operating:=public.get_loan_operating_state();
  v_settings:=v_settings||jsonb_build_object('saving_applications_enabled',v_operating->'savings_open','asset_applications_enabled',v_operating->'asset_open');
  v_eligibility:=v_eligibility||jsonb_build_object('applications_enabled',v_operating->'savings_open','eligible',coalesce((v_operating->>'savings_open')::boolean,false) and coalesce((v_eligibility->>'eligible')::boolean,false));
  return jsonb_build_object(
    'eligibility',v_eligibility,'settings',v_settings,'applications',v_apps,'loans',v_loans,
    'repayments',v_repayments,'asset_collateral',v_assets,'repayment_destination',v_destination
  );
end
$function$
;
