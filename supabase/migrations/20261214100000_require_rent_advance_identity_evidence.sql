-- Reuse the resident's private rent-plan portrait and ID number for Rent Advance.
create function private.require_rent_advance_identity(p_plan_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare
  v_plan public.rent_installment_applications%rowtype;
begin
  select * into v_plan from public.rent_installment_applications where id=p_plan_id for share;
  if not found or length(btrim(coalesce(v_plan.identity_number,''))) not between 4 and 35 then
    raise exception 'A National ID or passport number is required for Rent Advance';
  end if;
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id='rent-applicant-private' and o.name=v_plan.portrait_path
      and split_part(o.name,'/',1)=v_plan.customer_id::text
      and split_part(split_part(o.name,'/',2),'.',1)=v_plan.id::text
  ) then
    raise exception 'Upload a passport-style photograph on the rent plan before applying for Rent Advance';
  end if;
end $$;

create function private.require_rent_advance_request_identity()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform private.require_rent_advance_identity(new.plan_id);
  return new;
end $$;

create function private.require_rent_advance_offer_identity()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.rent_application_id is not null then
    perform private.require_rent_advance_identity(new.rent_application_id);
  end if;
  return new;
end $$;

revoke all on function private.require_rent_advance_identity(uuid),
  private.require_rent_advance_request_identity(),private.require_rent_advance_offer_identity()
  from public,anon,authenticated;
create trigger require_rent_advance_request_identity
before insert on private.rent_advance_simulation_requests
for each row execute function private.require_rent_advance_request_identity();
create trigger require_rent_advance_offer_identity
before insert on private.wallet_loan_simulation_offers
for each row execute function private.require_rent_advance_offer_identity();
