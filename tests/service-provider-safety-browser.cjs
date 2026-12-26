'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try {
  const page=await browser.newPage({viewport:{width:390,height:844}});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.setContent('<!doctype html><body><div id="customerServiceRequests"></div></body>');
  await page.evaluate(()=>{
   window.calls=[];window.details={amount_kes:100,submitted_reference:'QAFEE00001',requires_customer_match:true,destination:{display_name:'QA Service Till',account_type:'mpesa_till',till_number:'999999',legacy:false}};
   window.leogoAdminDb={rpc:async(name,args)=>{if(name==='admin_get_service_payment_review')return {data:window.details};window.calls.push({name,args});return {data:{ok:true}}}};
  });
  await page.addScriptTag({path:path.join(root,'admin/payment-verification-proof.js')});
  await page.evaluate(()=>{void window.leogoAdminDb.rpc('admin_verify_service_quotation_payment',{p_request_id:'qa',p_approved:true,p_notes:''});});
  const dialog=page.getByRole('dialog');await dialog.waitFor();
  assert.match(await dialog.textContent(),/KSh 100\.00.*Till 999999.*QAFEE00001/);
  await dialog.locator('[name=reference]').fill('QAFEE00002');await dialog.locator('[name=receivedAmount]').fill('100');await dialog.locator('[name=recipientVerified]').check();
  await dialog.getByRole('button',{name:'Record & continue'}).click();assert.equal(await page.evaluate(()=>window.calls.length),0);
  await dialog.locator('[name=reference]').fill('QAFEE00001');await dialog.locator('[name=receivedAmount]').fill('1');
  await dialog.getByRole('button',{name:'Record & continue'}).click();assert.equal(await page.evaluate(()=>window.calls.length),0);
  await dialog.locator('[name=receivedAmount]').fill('100');await dialog.getByRole('button',{name:'Record & continue'}).click();await page.waitForFunction(()=>window.calls.length===1);
  assert.match(await page.evaluate(()=>window.calls[0].args.p_notes),/Verified received amount \(KSh\): 100.00/);
  await page.evaluate(()=>{window.details={amount_kes:1000,submitted_reference:'QALABOUR001',requires_customer_match:true,destination:{display_name:'QA Service Till',account_type:'mpesa_till',till_number:'999999',legacy:false}};void window.leogoAdminDb.rpc('admin_verify_service_labour_payment',{p_request_id:'qa',p_approved:true,p_notes:''});});
  await dialog.waitFor();assert.match(await dialog.textContent(),/KSh 1000\.00.*QALABOUR001/);
  await dialog.locator('[name=reference]').fill('QALABOUR001');await dialog.locator('[name=receivedAmount]').fill('1000');await dialog.locator('[name=recipientVerified]').check();
  await dialog.getByRole('button',{name:'Record & continue'}).click();await page.waitForFunction(()=>window.calls.length===2);
  await page.evaluate(()=>{window.details={amount_kes:3000,submitted_reference:null,requires_customer_match:false,destination:{display_name:'QA Historical Till',account_type:'mpesa_till',till_number:'999999',legacy:true}};void window.leogoAdminDb.rpc('admin_verify_service_labour_payment',{p_request_id:'old',p_approved:true,p_customer_confirmed:true,p_legacy_rate:.1,p_notes:'Historical customer confirmation: QA historical completion proof'});});
  await dialog.waitFor();await dialog.locator('[name=reference]').fill('QAHISTORIC1');await dialog.locator('[name=receivedAmount]').fill('3000');await dialog.locator('[name=recipientVerified]').check();await dialog.getByRole('button',{name:'Record & continue'}).click();
  assert.equal(await page.evaluate(()=>window.calls.length),2);
  await dialog.locator('[name=legacyRecipientVerified]').check();await dialog.getByRole('button',{name:'Record & continue'}).click();await page.waitForFunction(()=>window.calls.length===3);
  assert.match(await page.evaluate(()=>window.calls[2].args.p_notes),/Original receiving account verified: yes/);
  assert.match(await page.evaluate(()=>window.calls[2].args.p_notes),/QA historical completion proof/);
  const app=read('js/app.js'),start=app.indexOf('const serviceQuoteExpired='),end=app.indexOf('const serviceQuoteLocationText=',start);assert.ok(start>=0&&end>start);
  await page.addScriptTag({content:
  "const customerServiceRequests=[{id:'qa-confirm',request_reference:'QA-COMPLETE',service_name:'Sample Service',business_name:'QA Provider',request_type:'direct',request_status:'in_progress',service_completion_status:'awaiting_customer_confirmation',service_completion_amount_kes:1000},{id:'qa-expired',request_reference:'QA-EXPIRED',service_name:'Example',request_type:'quotation',request_status:'quoted',provider_quote_kes:1000,quote_valid_until:'2020-01-01'}];const filteredCustomerServiceRequests=()=>customerServiceRequests;const receiptEscape=x=>String(x??'').replace(/[<>&]/g,'');const customerServiceReviewActionHtml=()=>'';const serviceRequestStatusText=x=>x;const customerOrderFormatDate=x=>x||'';const money=x=>'KSh '+x;const loadCustomerServiceRequests=async()=>{};const servicePaymentDestinationHtml=()=>'<p>QA receiving account</p>';"+
  app.slice(start,end)+"renderCustomerServiceRequests();"});
  assert.match(await page.locator('[data-customer-service-request="qa-confirm"]').textContent(),/Confirm the completed work/);
  assert.equal(await page.locator('[data-service-completion-form="qa-confirm"]').isVisible(),false);
  assert.equal(await page.locator('[data-service-quote-decision="qa-expired"][data-accept="true"]').count(),0);
  await page.evaluate(()=>{window.leogoAuth={client:{rpc:async(name,args)=>{window.calls.push({name,args});return {data:{destination:{account_type:'mpesa_till',till_number:'999999'}}}}}}});
  await page.locator('[data-service-completion-details="qa-confirm"]').click();await page.locator('[data-service-completion-form="qa-confirm"]').waitFor({state:'visible'});
  await page.locator('[data-service-completion-form="qa-confirm"] [name=confirmed]').check();
  await page.locator('[data-service-completion-form="qa-confirm"] [name=reference]').fill('QALABOUR002');await page.locator('[data-service-completion-form="qa-confirm"] button').click();
  await page.waitForFunction(()=>window.calls.some(c=>c.name==='customer_confirm_service_completion'));
  assert.match(app,/customer_create_service_request_v2/);assert.match(read('partner/partner.js'),/Report Work Finished/);assert.match(read('admin/admin.js'),/Verify Labour Payment/);
  assert.deepEqual(errors,[]);console.log('Service provider browser safeguards passed: exact fee/labour evidence, historical account confirmation, expiry and customer completion.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});