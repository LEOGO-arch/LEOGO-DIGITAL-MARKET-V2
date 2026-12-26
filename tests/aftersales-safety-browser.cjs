'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try{
  const p=await browser.newPage({viewport:{width:390,height:844}});
  const errors=[];p.on('pageerror',e=>errors.push(e.message));
  await p.setContent('<!doctype html><body><div id="customerAftersalesCaseList"></div></body>');
  await p.evaluate(()=>{
   window.calls=[];window.details={amount_kes:50,submitted_reference:'QASHIP0001',requires_customer_match:true,destination:{display_name:'QA transport account',account_type:'mpesa_till',till_number:'999999',legacy:false}};
   window.leogoAdminDb={rpc:async(name,args)=>{if(name==='admin_get_aftersales_fee_review')return {data:window.details};window.calls.push({name,args});return {data:{ok:true}}}};
  });
  await p.addScriptTag({path:path.join(root,'admin/payment-verification-proof.js')});
  await p.evaluate(()=>{void window.leogoAdminDb.rpc('admin_aftersales_verify_return_shipping_payment',{p_case_id:'qa',p_approve:true,p_note:'Verified return'});});
  const dialog=p.getByRole('dialog');await dialog.waitFor();
  assert.match(await dialog.textContent(),/KSh 50\.00.*Till 999999.*QASHIP0001/);
  await dialog.locator('[name=reference]').fill('QASHIP9999');
  await dialog.locator('[name=receivedAmount]').fill('50');
  await dialog.locator('[name=recipientVerified]').check();
  await dialog.getByRole('button',{name:'Record & continue'}).click();
  assert.equal(await p.evaluate(()=>window.calls.length),0);
  await dialog.locator('[name=reference]').fill('QASHIP0001');
  await dialog.getByRole('button',{name:'Record & continue'}).click();
  await p.waitForFunction(()=>window.calls.length===1);
  assert.match(await p.evaluate(()=>window.calls[0].args.p_note),/Verified received amount \(KSh\): 50.00/);
  await p.evaluate(()=>{window.details={amount_kes:75,submitted_reference:'QAEXCHG001',requires_customer_match:true,destination:{display_name:'QA transport account',account_type:'mpesa_till',till_number:'999999',legacy:false}};void window.leogoAdminDb.rpc('admin_aftersales_exchange_decide_cost',{p_case_id:'qa',p_payer:'customer',p_cost:75,p_reason:'Approved return delivery',p_payment_verified:true,p_payment_reference:'QAEXCHG001'});});
  await dialog.waitFor();
  await dialog.locator('[name=reference]').fill('QAEXCHG001');
  await dialog.locator('[name=receivedAmount]').fill('1');
  await dialog.locator('[name=recipientVerified]').check();
  await dialog.getByRole('button',{name:'Record & continue'}).click();
  assert.equal(await p.evaluate(()=>window.calls.length),1);
  await dialog.locator('[name=receivedAmount]').fill('75');
  await dialog.getByRole('button',{name:'Record & continue'}).click();
  await p.waitForFunction(()=>window.calls.length===2);
  assert.match(await p.evaluate(()=>window.calls[1].args.p_reason),/Payment notification reference: QAEXCHG001\nVerified received amount \(KSh\): 75.00/);
  const app=read('js/app.js'),start=app.indexOf('const renderCustomerAftersalesCases ='),end=app.indexOf("document.addEventListener('leogo:customer-aftersales-activity-loaded'",start);
  assert.ok(start>=0&&end>start);
  await p.addScriptTag({content:`
   const customerMarketplaceOrders=[{order_reference:'ORDER-1',aftersales_cases:[
    {case_reference:'CASE-A',product_name:'First purchased item',status:'submitted',issue_type:'damaged',preferred_solution:'refund',created_at:'2026-12-25'},
    {case_reference:'CASE-B',product_name:'Second purchased item',status:'resolved',issue_type:'incorrect',preferred_solution:'exchange',created_at:'2026-12-26'}]}];
    const receiptEscape=x=>String(x??'').replace(/[<>&]/g,'');
    const customerAftersalesStatusText=x=>x;
    const customerOrderFormatDate=x=>String(x||'');
  `+app.slice(start,end)+'renderCustomerAftersalesCases();'});
  assert.equal(await p.locator('.customer-aftersales-case-card').count(),2);
  assert.match(await p.locator('[data-aftersales-case-reference="CASE-A"]').textContent(),/First purchased item/);
  assert.match(await p.locator('[data-aftersales-case-reference="CASE-B"]').textContent(),/Second purchased item/);
  assert.match(app,/customer_list_marketplace_aftersales_cases/);
  assert.match(app,/evidencePath&&!requestAttempted/);
  assert.match(read('admin/aftersales-negotiation.js'),/record_wallet_refund/);
  assert.match(read('admin/aftersales-liability.js'),/customer_refund/);
  assert.deepEqual(errors,[]);
  console.log('Aftersales browser regression passed: per-item case history and exact return/exchange evidence.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
