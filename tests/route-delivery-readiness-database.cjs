'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {PGlite}=require(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const {fixture,extract,read,root}=require('./route-delivery-database.cjs');
(async()=>{
 const db=new PGlite();let checks=0;
 const value=async(q,p=[])=>Object.values((await db.query(q,p)).rows[0])[0];
 const check=(v,label)=>{assert.ok(v,label);checks++;};
 const rejects=async(fn,re,label)=>{await assert.rejects(fn,re,label);checks++;};
 const uid=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
 const auth=async n=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[n?uid(n):'']);
 const cart=(id=10)=>JSON.stringify([{product_id:uid(id),quantity:1}]);
 const quote=(id=10,county='Siaya')=>value("select public.public_route_delivery_quote($1::jsonb,$2,'cbd',null)",[cart(id),county]);
 try{
  await db.exec(fixture);
  for(const [file,name] of [
   ['20261104100000_product_delivery_duration_estimates.sql','public.public_delivery_eta_settings'],
   ['20261129150000_pinned_distance_pricing_guidance.sql','public.customer_create_marketplace_order'],
   ['202611050001_dual_pricing_stage.sql','public.customer_market_day_checkout_quote'],
   ['202611050001_dual_pricing_stage.sql','public.seller_save_product_with_variants']])await db.exec(extract('supabase/migrations/'+file,name));
  await db.exec(read('supabase/migrations/20261222041906_route_weight_volume_delivery_pricing.sql'));
  await db.exec("insert into public.kenya_counties values('047','Nairobi',true),('041','Siaya',true),('042','Kisumu',true);insert into public.kenya_subcounties values('047a','047','Westlands',true),('041a','041','Alego',true),('042a','042','Kisumu Central',true)");
  for(const n of [1,2,3,4,5,6,7,8])await db.query('insert into auth.users(id) values($1)',[uid(n)]);
  await db.query("insert into public.seller_accounts(user_id,county,sub_county,county_code,sub_county_code,business_name) values($1,'Nairobi','Westlands','047','047a','Nairobi seller'),($2,'Kisumu','Kisumu Central','042','042a','Kisumu seller'),($3,'Legacy County',null,null,null,'Legacy seller')",[uid(2),uid(4),uid(5)]);
  await db.query('insert into public.seller_products(id,seller_id) values($1,$2),($3,$4),($5,$2)',[uid(10),uid(2),uid(11),uid(4),uid(12)]);
  const profile={county_code:'047',sub_county_code:'047a',weight_min_kg:1,weight_max_kg:2,length_cm:10,width_cm:10,height_cm:10};
  await auth(2);await db.query('select private.save_product_delivery_package($1,$2::jsonb)',[uid(10),JSON.stringify(profile)]);
  await auth(4);await db.query('select private.save_product_delivery_package($1,$2::jsonb)',[uid(11),JSON.stringify({...profile,county_code:'042',sub_county_code:'042a'})]);
  await auth(0);
  const migration=fs.readdirSync(path.join(root,'supabase/migrations')).find(p=>p.endsWith('_delivery_route_readiness_followup.sql'));
  await db.exec(read('supabase/migrations/'+migration));
  check(Number(await value('select count(*) from public.delivery_pricing_routes where is_active'))===0,'Follow-up activates no routes');
  const before=await quote(11);
  check(before.quotation_required&&before.delivery_fee_kes===null&&before.max_minutes===null,'Unconfigured remote route has no price or promise');
  const bands=[{basis:'weight',min_value:0,max_value:10,charge_kes:100},{basis:'volume',min_value:0,max_value:1,charge_kes:200}];
  await auth(1);
  const route=await value('select public.admin_save_delivery_route($1::jsonb)',[JSON.stringify({origin_county_code:'047',destination_county_code:'041',is_active:true,min_minutes:1440,max_minutes:2880,bands})]);
  assert.deepEqual(await quote(11),before,'Activating Nairobi route does not change Kisumu fallback');checks++;
  check((await quote()).delivery_fee_kes===200,'Configured route retains higher applicable charge');
  check((await quote(12)).quotation_required,'Missing package uses safe quote fallback');
  check((await quote(10,'Nairobi')).reason==='local_delivery','Same-county pricing path remains local');
  check((await quote(10,'')).reason==='delivery_location_required','Unknown county produces no destination promise');
  await auth(3);
  const readQuote=()=>value("select public.customer_market_day_checkout_quote($1::jsonb,'cbd','Siaya','Alego','Fixture',null,null)",[cart(11)]);
  const q=await readQuote();check(q.checkout_ready===false&&q.grand_total_kes===null&&q.route_delivery.quotation_required,'Checkout preview has no payable total for unquoted route');
  const countBefore=await value('select count(*) from public.marketplace_orders');
  const stockBefore=await value('select quantity_available from public.seller_products where id=$1',[uid(11)]);
  await rejects(()=>value("select public.customer_create_marketplace_order($1::jsonb,'Fixture customer','0700000000','cbd','Siaya','Alego','Fixture','Fixture',null,null,'cod','Fixture')",[cart(11)]),/quotation required/,'Direct order RPC cannot bypass quote requirement');
  check(await value('select count(*) from public.marketplace_orders')===countBefore,'Rejected quote creates no order/payment history');
  check(await value('select quantity_available from public.seller_products where id=$1',[uid(11)])===stockBefore,'Rejected quote reserves no stock');
  const local=await value("select public.customer_market_day_checkout_quote($1::jsonb,'cbd','Nairobi','Westlands','Fixture',null,null)",[cart()]);
  check(Number(local.delivery_fee_kes)===50,'Local fee stays unchanged');
  await auth(1);
  await db.query('update public.delivery_pricing_routes set is_active=false where id=$1',[route.id]);
  check((await quote()).quotation_required,'Inactive matching route uses safe quotation fallback');
  await db.query('update public.delivery_pricing_routes set is_active=true where id=$1',[route.id]);
  await db.query('update public.product_delivery_packages set weight_max_kg=20 where product_id=$1',[uid(10)]);
  check((await quote()).quotation_reason==='band_coverage_exceeded','Overflow is a quotation state, never lower-band pricing');
  await db.query("insert into public.seller_accounts(user_id,county,sub_county) values($1,' nairobi ',' westlands ')",[uid(6)]);
  check((await value('select county_code from public.seller_accounts where user_id=$1',[uid(6)]))==='047','Registration normalizes existing county name');
  check((await value('select sub_county_code from public.seller_accounts where user_id=$1',[uid(6)]))==='047a','Registration resolves only a matching existing subcounty');
  await rejects(()=>db.query("insert into public.seller_accounts(user_id,county,sub_county) values($1,'Invented County','Fake')",[uid(7)]),/active seller registration county/,'Registration rejects invented county');
  await rejects(()=>db.query("insert into public.seller_accounts(user_id,county,sub_county,county_code,sub_county_code) values($1,'Nairobi','Alego','047','041a')",[uid(8)]),/belonging to the chosen county/,'Registration rejects cross-county subcounty');
  await db.query("update public.seller_accounts set application_status='suspended' where user_id=$1",[uid(5)]);
  check((await value('select county from public.seller_accounts where user_id=$1',[uid(5)]))==='Legacy County','Legacy status-only updates do not rewrite or break old accounts');
  const report=await value('select public.admin_delivery_package_readiness(1,0)');
  check(report.total===1&&report.products.length===1,'Admin report identifies missing legacy profiles and is paginated');
  check(report.products[0].missing_weight&&report.products[0].missing_dimensions,'Admin report distinguishes missing measurements');
  check(!('phone' in report.products[0])&&!('email' in report.products[0]),'Report excludes private contact details');
  check((await value('select public.admin_delivery_package_readiness(1,1)')).products.length===0,'Report offset is stable');
  await rejects(()=>value('select public.admin_delivery_package_readiness(101,0)'),/Invalid readiness report page/,'Report rejects unbounded page');
  await auth(3);await rejects(()=>value('select public.admin_delivery_package_readiness(50,0)'),/permission required/,'Customers cannot view Admin inventory report');
  await auth(0);await rejects(()=>value('select public.admin_delivery_package_readiness(50,0)'),/permission required/,'Anonymous callers cannot view Admin inventory report');
  console.log('Delivery readiness PostgreSQL: '+checks+' assertions passed; no live database used.');
 }finally{await db.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
