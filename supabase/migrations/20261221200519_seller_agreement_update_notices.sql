-- Notify each registered seller only when a new seller agreement version is published.
-- No historical backfill and no changes to terms, acceptances or mail configuration.
create unique index if not exists seller_agreement_email_event_uidx
  on public.order_email_outbox(event_key)
  where left(event_key,17)='seller_agreement_';

create or replace function private.notify_seller_agreement_publication()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_title text := 'Seller Agreement updated — version '||new.version::text;
  v_message text := 'LEOGO has published Seller Agreement version '||new.version::text||
    '. Open the Seller Portal, review the new agreement and accept it. Your previous acceptance remains on file.';
begin
  if new.partner_type<>'seller' or new.version<=1 or new.updated_by is null
     or new.updated_by is distinct from auth.uid()
     or not coalesce(private.is_leogo_admin('settings.manage'),false) then
    return new;
  end if;

  -- The agreement table's primary key ensures one publication per version.
  insert into public.partner_notifications(user_id,partner_type,event_type,title,message,source_type,action_view,metadata)
  select s.user_id,'seller','seller_agreement_updated',v_title,v_message,'seller_agreement','profile',
    jsonb_build_object('version',new.version)
  from public.seller_accounts s;

  -- Use verified login addresses and the existing transactional worker.
  insert into public.order_email_outbox(event_key,recipient_email,recipient_name,subject,template_data,status)
  select 'seller_agreement_'||new.version::text||'_'||s.user_id::text,
    btrim(u.email),'LEOGO Seller','LEOGO: '||v_title,
    jsonb_build_object('kind','admin_custom','purpose','partner_approval',
      'customer_name','LEOGO Seller','custom_message',v_message||
      ' Sign in at https://leogo.co.ke/partner/. This is an automatic service notice.',
      'agreement_version',new.version),'pending'
  from public.seller_accounts s join auth.users u on u.id=s.user_id
  where u.email_confirmed_at is not null and nullif(btrim(u.email),'') is not null
  on conflict (event_key) where left(event_key,17)='seller_agreement_' do nothing;
  return new;
end;
$function$;
revoke all on function private.notify_seller_agreement_publication() from public,anon,authenticated;
drop trigger if exists seller_agreement_publication_notice on public.leogo_partner_terms;
create trigger seller_agreement_publication_notice
after insert on public.leogo_partner_terms
for each row when (new.partner_type='seller' and new.version>1)
execute function private.notify_seller_agreement_publication();
