-- Health safety stabilization phase 1. No existing product/order is modified.
-- Admin can return an approved listing for re-review; past order item snapshots remain intact.
CREATE OR REPLACE FUNCTION public.admin_review_health_medicine_product(p_record_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_before jsonb;v_after jsonb;v_provider uuid;v_status text;v_name text;
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision not in ('approve','reject','under_review','changes_requested') then raise exception 'Unsupported decision'; end if;
  if p_decision in ('reject','changes_requested') and char_length(btrim(coalesce(p_notes,'')))<3 then
    raise exception 'A clear reason is required';
  end if;

  -- Approval must record what the reviewer checked, not infer classification from the name.
  if p_decision='approve' and (char_length(btrim(coalesce(p_notes,'')))<24
      or lower(btrim(coalesce(p_notes,''))) not like 'classification verified:%') then
    raise exception 'Record Classification verified: followed by the verified category and evidence/source before approving a Health product';
  end if;

  select to_jsonb(p),p.provider_id,p.product_name
  into v_before,v_provider,v_name
  from public.health_medicine_products p
  where p.id=p_record_id for update;
  if v_before is null then raise exception 'Health & Medicine product not found'; end if;

  if p_decision='approve' and not exists(
    select 1 from public.health_medicine_accounts h
    where h.user_id=v_provider and h.application_status='approved'
  ) then raise exception 'Provider must remain approved before a Health & Medicine product can be approved'; end if;

  v_status:=case p_decision when 'approve' then 'approved' when 'reject' then 'rejected'
    when 'changes_requested' then 'changes_requested' else 'under_review' end;

  update public.health_medicine_products set
    approval_status=v_status,
    approved_at=case when p_decision='approve' then now() when p_decision='changes_requested' then null else approved_at end,
    approved_by=case when p_decision='approve' then auth.uid() when p_decision='changes_requested' then null else approved_by end,
    admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
    updated_at=now()
  where id=p_record_id
    and (approval_status in ('pending','under_review','changes_requested')
      or (approval_status='approved' and p_decision='changes_requested'));

  if not found then raise exception 'Health & Medicine product has already been reviewed'; end if;

  select to_jsonb(p) into v_after from public.health_medicine_products p where p.id=p_record_id;

  insert into public.partner_notifications(user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata)
  values(
    v_provider,'health_medicine','health_medicine_product_'||v_status,
    'Health & Medicine product '||case p_decision when 'approve' then 'approved' when 'changes_requested' then 'needs correction' when 'reject' then 'not approved' else 'under review' end,
    coalesce(v_name,'Product')||case p_decision
      when 'approve' then ' is approved and can appear in Health & Medicine.'
      when 'changes_requested' then ' needs changes before it can be approved.'
      when 'reject' then ' was not approved. Review the Admin note.'
      else ' is being reviewed by LEOGO Admin.' end,
    'health_medicine_product',p_record_id,'health-products',jsonb_build_object('status',v_status)
  );

  perform private.write_admin_audit(
    'approval.health_medicine.product.'||p_decision,'health_medicine_product',p_record_id::text,
    v_before,v_after,jsonb_build_object('notes',p_notes)
  );
  return jsonb_build_object('ok',true,'status',v_status);
end;
$function$;
revoke all on function public.admin_review_health_medicine_product(uuid,text,text) from public,anon;
grant execute on function public.admin_review_health_medicine_product(uuid,text,text) to authenticated;

-- Temporary fail-closed clinical hold. Rx preparation/handover must not be enabled
-- simply because a payment and prescription file exist. A later reviewed migration
-- will replace this hold with credential-bound pharmacist decisions.
create or replace function private.health_prescription_fulfillment_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
begin
  if new.order_status in ('accepted','preparing','ready_for_handover','handed_to_leogo','delivered')
    and (new.prescription_required or exists (
      select 1 from public.health_medicine_order_items i
      where i.order_id=new.id and i.requires_prescription
    )) then
    raise exception 'Prescription-required order is on clinical safety hold until pharmacist review is available';
  end if;
  return new;
end;
$hold$;
revoke all on function private.health_prescription_fulfillment_hold() from public,anon,authenticated;
drop trigger if exists health_prescription_fulfillment_hold on public.health_medicine_orders;
create trigger health_prescription_fulfillment_hold before update of order_status
on public.health_medicine_orders for each row execute function private.health_prescription_fulfillment_hold();
