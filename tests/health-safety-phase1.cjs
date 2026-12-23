/* Health safety phase 1 regression in isolated PostgreSQL & a fake Partner render surface. No live writes. */
'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {PGlite}=require(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const root=path.join(__dirname,'..');
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
const partner=read('partner/health.js');
const admin=read('admin/health.js');
const migration=read('supabase/migrations/20261223185829_health_phase1_safety_controls.sql');
const rxMigration=read('supabase/migrations/20261223190236_health_phase1_prescription_intake_hold.sql');
for(const file of ['partner/health.js','admin/health.js','admin/admin.js'])new Function(read(file));
assert.match(partner,/\$\$\('\[data-health-prescription\]',target\)\.forEach/);
assert.match(partner,/\$\$\('\[data-health-order-status\]',target\)\.forEach/);
assert.match(partner,/!handoverBlocked&&!clinicalHold/);
assert.match(admin,/data-health-safety-rereview/);
assert.match(read('js/app.js'),/healthCartRequiresPrescription\(\)&&!await refreshRxReview/);
assert.match(read('js/health.js'),/row.cart_eligible&&row.availability_status/);
assert.match(rxMigration,/and not p.requires_prescription/);
assert.match(read('partner/index.html'),/<option value="">Choose verified classification<\/option>/);
assert.match(read('admin/admin.js'),/classification verified:/i);
assert.doesNotMatch(read('admin/index.html'),/Prescription-required medicines never enter this queue|prescription-required medicines remain enquiry-only/);
const renderSrc=partner.slice(partner.indexOf('  const renderOrders=()=>{'),partner.indexOf('  async function loadOrders(){'));
const bind=[];
const target={innerHTML:'',querySelector:()=>null,querySelectorAll(selector){return [{addEventListener:(event,cb)=>bind.push({selector,event,cb})}]}};
const nodes=new Map([['#healthMedicineOrderList',target]]);
const $=key=>nodes.get(key)||null;
const $$=(s,r)=>Array.from(r.querySelectorAll(s));
const esc=v=>String(v??'');
const run=Function('$','$$','orders','settlements','escapeHtml','orderNextAction','orderStatusLabel','paymentStatusLabel',renderSrc+'\nrenderOrders();');
const fixture={id:'local-fixture',order_reference:'TEST',order_status:'placed',payment_status:'verified_paid',created_at:'2026-01-01',items:[{product_name:'Fixture',quantity:1,unit_price_kes:1}]};
run($,$$,[fixture],new Map(),esc,()=>['accepted','Accept Order'],esc,esc);
assert.equal(bind.length,2);
assert.match(target.innerHTML,/data-health-order-status="accepted"/);
run($,$$,[{...fixture,prescription_required:true,prescription_path:'dummy-test.pdf'}],new Map(),esc,()=>['accepted','Accept Order'],esc,esc);
assert.match(target.innerHTML,/Clinical safety hold/);
assert.doesNotMatch(target.innerHTML,/data-health-order-status=/);
assert.match(target.innerHTML,/View Doctor Prescription/);
(async()=>{
 const db=new PGlite();
 try{
 await db.exec(`
 create role anon; create role authenticated;
 create schema auth; create schema private;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create function private.is_leogo_admin(text) returns boolean language sql stable as $$select auth.uid()='00000000-0000-0000-0000-000000000001'::uuid$$;
 create table public.health_medicine_accounts(user_id uuid primary key,application_status text);
 create table public.health_medicine_products(id uuid primary key,provider_id uuid,product_name text,approval_status text,approved_at timestamptz,approved_by uuid,admin_notes text,updated_at timestamptz,quantity_available integer);
 create table public.health_medicine_orders(id uuid primary key,order_status text,prescription_required boolean);
 create table public.health_medicine_order_items(order_id uuid,requires_prescription boolean,product_id uuid);
 create table public.partner_notifications(user_id uuid,partner_type text,event_type text,title text,message text,source_type text,source_id uuid,action_view text,metadata jsonb);
 create table public.audit_test(action text,entity text,record_id text,before jsonb,after jsonb,meta jsonb);
 create function private.write_admin_audit(text,text,text,jsonb,jsonb,jsonb) returns void language sql as $$insert into public.audit_test values($1,$2,$3,$4,$5,$6)$$;
 insert into public.health_medicine_accounts values('00000000-0000-0000-0000-000000000002','approved');
 insert into public.health_medicine_products values('00000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002','fixture','approved',now(),'00000000-0000-0000-0000-000000000001',null,now(),10),
 ('00000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000002','fixture-pending','pending',null,null,null,now(),10);
 insert into public.health_medicine_orders values('00000000-0000-0000-0000-000000000010','placed',false),('00000000-0000-0000-0000-000000000011','placed',true),('00000000-0000-0000-0000-000000000012','placed',false);
 insert into public.health_medicine_order_items values('00000000-0000-0000-0000-000000000010',false,'00000000-0000-0000-0000-000000000003'),('00000000-0000-0000-0000-000000000012',true,'00000000-0000-0000-0000-000000000003');
 `);
 await db.exec(migration);
 await db.exec("alter table public.health_medicine_products add column requires_prescription boolean not null default false;");
 // Test the exact trigger section independently; production listing shape is verified on staging.
 await db.exec(rxMigration.slice(rxMigration.indexOf('create or replace function private.health_prescription_intake_hold')));
 await assert.rejects(db.exec("insert into public.health_medicine_orders values('00000000-0000-0000-0000-000000000099','placed',true)"),/Prescription checkout is temporarily unavailable/);
 await db.exec("insert into public.health_medicine_products values('00000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000002','fixture-rx','pending',null,null,null,now(),10,true)");
 await assert.rejects(db.exec("update public.health_medicine_products set approval_status='approved' where id='00000000-0000-0000-0000-000000000005'"),/clinical safety hold/);
 const approved='00000000-0000-0000-0000-000000000003',pending='00000000-0000-0000-0000-000000000004';
 await db.query("select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false)");
 await assert.rejects(db.query("select public.admin_review_health_medicine_product($1,'changes_requested','Review classification')",[approved]),/Approval permission required/);
 await db.query("select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false)");
 await assert.rejects(db.query("select public.admin_review_health_medicine_product($1,'approve',null)",[pending]),/Classification verified/);
 await db.query("select public.admin_review_health_medicine_product($1,'approve','Classification verified: non-medicine, local fixture evidence')",[pending]);
 await db.query("select public.admin_review_health_medicine_product($1,'changes_requested','Review classification')",[approved]);
 assert.equal((await db.query("select approval_status, quantity_available from public.health_medicine_products where id=$1",[approved])).rows[0].approval_status,'changes_requested');
 assert.equal((await db.query("select quantity_available from public.health_medicine_products where id=$1",[approved])).rows[0].quantity_available,10);
 assert.equal((await db.query("select count(*)::int as n from public.audit_test")).rows[0].n,2);
 await db.exec("update public.health_medicine_orders set order_status='accepted' where id='00000000-0000-0000-0000-000000000010'");
 for(const id of ['00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000012']){
  for(const status of ['accepted','preparing','ready_for_handover','handed_to_leogo','delivered'])await assert.rejects(db.query("update public.health_medicine_orders set order_status=$1 where id=$2",[status,id]),/clinical safety hold/);
 }
 assert.equal((await db.query("select count(*)::int as n from public.health_medicine_orders where order_status='placed'")).rows[0].n,2);
 const perms=(await db.query("select has_function_privilege('anon','public.admin_review_health_medicine_product(uuid,text,text)','EXECUTE') as anon,has_function_privilege('authenticated','private.health_prescription_fulfillment_hold()','EXECUTE') as direct_hold")).rows[0];
 assert.equal(perms.anon,false);assert.equal(perms.direct_hold,false);
 console.log('Health safety phase 1 regression checks passed.');
 }finally{await db.close();}
})().catch(err=>{console.error(err);process.exitCode=1;});
