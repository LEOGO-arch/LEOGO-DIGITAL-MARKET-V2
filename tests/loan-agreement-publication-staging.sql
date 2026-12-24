begin;
do $test$
declare reviewer uuid; borrower uuid:=gen_random_uuid(); old_master uuid; new_master uuid; product_id uuid; body text:=repeat('Synthetic agreement test. ',8)||' **Bold** <u>Underlined</u>'; payload jsonb; published jsonb;
begin
 select user_id into strict reviewer from public.admin_users where role='super_admin' and status='active' limit 1;
 select id into strict old_master from private.loan_simulation_terms where product='master' and published_at is not null order by published_at desc,id desc limit 1;
 select id into strict product_id from private.loan_simulation_terms where product='savings_history' and published_at is not null order by published_at desc,id desc limit 1;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 new_master:=public.admin_save_loan_simulation_terms('master','qa-'||gen_random_uuid(),body,false);
 if public.get_loan_simulation_terms() @> jsonb_build_array(jsonb_build_object('id',new_master)) then raise exception 'Draft leaked to customers';end if;
 perform public.admin_save_loan_simulation_terms('master',(select version from private.loan_simulation_terms where id=new_master),body,true);
 published:=public.get_loan_simulation_terms();
 if not published @> jsonb_build_array(jsonb_build_object('id',new_master,'body',body)) then raise exception 'Published formatted terms missing';end if;
 begin perform public.admin_save_loan_simulation_terms('master',(select version from private.loan_simulation_terms where id=new_master),body||' edit',true);raise exception 'unexpected modification';exception when others then if SQLERRM not like '%Published versions cannot be edited%' then raise;end if;end;
 insert into auth.users(id,email,aud,role) values(borrower,'agreement-qa-'||borrower||'@example.invalid','authenticated','authenticated');
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 update public.wallet_loan_settings set applications_enabled=true where id=1;
 payload:=jsonb_build_object('loan_type','savings_history','consent_accepted',true,'application_agreement_accepted',true,'application_agreement_version','1.0-application-preview','applicant_agreement_name','Synthetic QA','purpose','Synthetic agreement test','identity_type','national_id','identity_number','QA12345','application_master_terms_id',old_master,'application_product_terms_id',product_id);
 begin perform public.submit_wallet_loan_application_v3(payload);raise exception 'unexpected application';exception when others then if SQLERRM not like '%published loan agreement has changed%' then raise;end if;end;
 begin perform public.submit_wallet_loan_application_v3(payload||jsonb_build_object('application_master_terms_id',new_master));raise exception 'unexpected application';exception when others then if SQLERRM not ilike '%upload%' then raise;end if;end;
end $test$;
rollback;