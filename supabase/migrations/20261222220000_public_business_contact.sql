-- Public contact projection only. Do not expose the business_settings row,
-- internal identifiers, tax/registration fields, branding or financial settings.
create or replace function public.get_public_business_contact()
returns jsonb language sql stable security definer set search_path=''
as $function$
  select jsonb_build_object(
    'business_name', business_name,
    'primary_email', primary_email,
    'secondary_email', secondary_email,
    'primary_phone', primary_phone,
    'customer_support_contact', customer_support_contact,
    'alternative_phone', alternative_phone,
    'whatsapp_number', whatsapp_number,
    'physical_address', physical_address,
    'town', town, 'county', county,
    'working_hours', working_hours,
    'facebook_name', facebook_name, 'facebook_url', facebook_url,
    'tiktok_name', tiktok_name, 'tiktok_url', tiktok_url,
    'instagram_name', instagram_name, 'instagram_url', instagram_url
  ) from public.business_settings where id=1;
$function$;
revoke all on function public.get_public_business_contact() from public, anon, authenticated;
grant execute on function public.get_public_business_contact() to anon, authenticated;
