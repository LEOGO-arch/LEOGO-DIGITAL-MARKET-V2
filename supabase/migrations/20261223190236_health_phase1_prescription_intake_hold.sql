-- Temporary prescription intake hold while clinical review and refund handling are unfinished.
-- Keeps the existing Rx upload schema and checkout RPC for future controlled activation.
-- No table rows, existing stock, fee, payment or settlement are changed.
create or replace function public.public_list_health_medicine()
returns jsonb
language sql
security definer
set search_path=''
as $function$
  select jsonb_build_object(
    'providers',coalesce((
      select jsonb_agg(jsonb_build_object(
        'provider_id',h.user_id,
        'business_name',h.business_name,
        'business_type',h.business_type,
        'other_business_type',h.other_business_type,
        'county',h.county,
        'sub_county',h.sub_county,
        'town',h.town,
        'location_details',h.location_details,
        'shop_map_link',h.shop_map_link,
        'business_description',h.business_description,
        'profile_picture_path',h.profile_picture_path,
        'availability_status',h.availability_status,
        'approved_product_count',(select count(*) from public.health_medicine_products p where p.provider_id=h.user_id and p.approval_status='approved' and p.availability_status<>'inactive'),
        'approved_service_count',(select count(*) from public.health_specialist_services s where s.provider_id=h.user_id and s.approval_status='approved' and s.listing_status='active')
      ) order by h.business_name)
      from public.health_medicine_accounts h
      where h.application_status='approved'
        and h.availability_status<>'closed'
    ),'[]'::jsonb),
    'products',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',p.id,
        'provider_id',p.provider_id,
        'provider_name',h.business_name,
        'business_type',h.business_type,
        'product_name',p.product_name,
        'product_kind',p.product_kind,
        'medicine_classification',p.medicine_classification,
        'requires_prescription',p.requires_prescription,
        'brand',p.brand,
        'description',p.description,
        'price_kes',p.price_kes,
        'quantity_available',p.quantity_available,
        'measurement_unit',p.measurement_unit,
        'image_path',p.image_path,
        'availability_status',p.availability_status,
        'order_mode',p.order_mode,
        'cart_eligible',(p.order_mode='cart' and p.availability_status='available' and p.quantity_available>0 and not p.requires_prescription),
        'county',h.county,
        'sub_county',h.sub_county,
        'town',h.town,
        'location_details',h.location_details
      ) order by p.updated_at desc)
      from public.health_medicine_products p
      join public.health_medicine_accounts h on h.user_id=p.provider_id
      where h.application_status='approved'
        and h.availability_status<>'closed'
        and p.approval_status='approved'
        and p.availability_status<>'inactive'
    ),'[]'::jsonb)
  );
$function$;
revoke all on function public.public_list_health_medicine() from public;
grant execute on function public.public_list_health_medicine() to anon,authenticated;

create or replace function private.health_prescription_intake_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
begin
  if new.prescription_required then
    raise exception 'Prescription checkout is temporarily unavailable until verified pharmacist review is operational';
  end if;
  return new;
end;
$hold$;
revoke all on function private.health_prescription_intake_hold() from public,anon,authenticated;
drop trigger if exists health_prescription_intake_hold on public.health_medicine_orders;
create trigger health_prescription_intake_hold before insert on public.health_medicine_orders
for each row execute function private.health_prescription_intake_hold();

create or replace function private.health_prescription_product_review_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
begin
  if new.requires_prescription and new.approval_status='approved' then
    raise exception 'Prescription product approval is temporarily on clinical safety hold';
  end if;
  return new;
end;
$hold$;
revoke all on function private.health_prescription_product_review_hold() from public,anon,authenticated;
drop trigger if exists health_prescription_product_review_hold on public.health_medicine_products;
create trigger health_prescription_product_review_hold before insert or update of approval_status,requires_prescription on public.health_medicine_products
for each row execute function private.health_prescription_product_review_hold();
