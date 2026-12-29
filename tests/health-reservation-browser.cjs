/* Browser regression for the Health-only payment gate and shared Admin proof modal. */
'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
(async()=>{
 const browser=await chromium.launch({headless:true});
 try{
  const page=await browser.newPage({viewport:{width:390,height:844}});
  const html=read('index.html'),app=read('js/app.js');
  const start=html.indexOf('<div class="checkout-step" id="checkoutPaymentStep"'),end=html.indexOf('<div class="order-created-panel" id="orderCreatedPanel"',start);
  const markup=html.slice(start,end).replace('id="checkoutPaymentStep" hidden','id="checkoutPaymentStep"')+'</div>';
  await page.setContent('<!doctype html><html><head><style>'+read('css/style.css')+'</style></head><body>'+markup+'<div id="receiptHarness"></div></body></html>');
  const sourceStart=app.indexOf('function syncSelectedPaymentPresentation() {'),sourceEnd=app.indexOf('    const due=checkoutExternalAmountDueNumber();',sourceStart);
  assert.ok(sourceStart>=0&&sourceEnd>sourceStart);
  await page.evaluate(src=>{
    window.testHealthPayment=new Function('selectedCheckoutPayment','health',`const cartHasSource=kind=>health&&kind==='health_medicine';const by=id=>document.getElementById(id),paymentMethodButtons=document.querySelectorAll('[data-payment-method]');
const lppDepositForm=by('lppDepositForm'),walletCheckoutPanel=by('walletCheckoutPanel'),standardPaymentProof=by('standardPaymentProof'),checkoutPaymentDestination=by('checkoutAdminPaymentDestination'),paymentRuleNotice=document.querySelector('.payment-rule-notice'),codOrderFirstNote=null,paymentOrderSummary=document.querySelector('.payment-order-summary'),makeCheckoutOrder=by('makeCheckoutOrder'),standardPaymentActions=by('standardPaymentActions'),selectedPaymentStatus=by('selectedPaymentStatus');${src}}syncSelectedPaymentPresentation();`);
  },app.slice(sourceStart,sourceEnd));
  await page.evaluate(()=>window.testHealthPayment('till',true));
  assert.equal(await page.locator('#checkoutAdminPaymentDestination').isVisible(),false);
  assert.equal(await page.locator('#standardPaymentProof').isVisible(),false);
  assert.equal(await page.locator('[data-payment-method="till"] small').isVisible(),false);
  assert.equal(await page.locator('#makeCheckoutOrder').textContent(),'Reserve Health Order');
  await page.evaluate(()=>window.testHealthPayment('cod',true));
  assert.equal(await page.locator('#standardPaymentProof').isVisible(),false);
  await page.evaluate(()=>window.testHealthPayment('wallet',true));
  assert.equal(await page.locator('#makeCheckoutOrder').isVisible(),false);
  await page.evaluate(()=>window.testHealthPayment('till',false));
  assert.equal(await page.locator('[data-payment-method="till"] small').isVisible(),true);
  assert.equal(await page.locator('#makeCheckoutOrder').textContent(),'Make Order');
  const fstart=app.indexOf('const healthReceiptOpen=healthOrder'),fend=app.indexOf('      const canConfirmHealth=',fstart);
  await page.evaluate(src=>{window.renderReceipt=new Function('order',`const healthOrder=true,receiptEscape=x=>String(x),money=x=>'KSh '+x,customerOrderFormatDate=x=>x;${src} document.getElementById('receiptHarness').innerHTML=healthPaymentForm;`);},app.slice(fstart,fend));
  const live={id:'qa',reservation_key:'qa',payment_status:'awaiting_payment',order_status:'placed',reservation_expires_at:new Date(Date.now()+60000).toISOString(),payment_method:'till',grand_total_kes:155,payment_destination:{number:'999999999'}};
  await page.evaluate(order=>window.renderReceipt(order),live);
  assert.match(await page.locator('#receiptHarness').textContent(),/Pay KSh 155 to Till 999999999/);
  await page.evaluate(order=>window.renderReceipt(order),{...live,order_status:'cancelled'});
  assert.match(await page.locator('#receiptHarness').textContent(),/Do not pay/);
  assert.doesNotMatch(await page.locator('#receiptHarness').textContent(),/999999999/);
  await page.evaluate(order=>window.renderReceipt(order),{...live,payment_status:'verified_paid'});
  assert.equal(await page.locator('#receiptHarness form').count(),0);
  // Run the actual shared Admin script against synthetic payment RPCs; no connection to real accounts.
  await page.setContent('<!doctype html><body></body>');
  await page.evaluate(()=>{
   window.calls=[];window.leogoAdminDb={rpc:async(name,args)=>{
    window.calls.push({name,args});
    if(name==='admin_get_health_payment_review')return {data:{amount_kes:50,submitted_reference:'QAABC123',requires_customer_match:true,healthPayment:true,destination:{account_type:'mpesa_till',till_number:'999999999',verification_key:'999999999'}}};
    return {data:{ok:true}};
   }};
  });
  await page.addScriptTag({content:read('admin/payment-verification-proof.js')});
  await page.evaluate(()=>{window.verification=window.leogoAdminDb.rpc('admin_review_health_specialist_booking_payment',{p_booking_id:'qa',p_decision:'verify',p_notes:null});});
  await page.locator('#leogoPaymentNoticeOverlay').waitFor();
  await page.locator('[name=reference]').fill('QAABC123');await page.locator('[name=receivedAmount]').fill('50');
  await page.locator('[name=recipientVerified]').check();await page.locator('[name=healthDestination]').fill('888888888');await page.locator('[name=healthPayer]').fill('+254700000003');
  await page.locator('#leogoPaymentNoticeOverlay [type=submit]').click();
  assert.equal(await page.locator('#leogoPaymentNoticeOverlay').isVisible(),true);
  assert.match(await page.locator('[data-error]').textContent(),/independently verified receiving account/);
  assert.equal(await page.evaluate(()=>window.calls.length),1);
  await page.locator('[name=healthDestination]').fill('999999999');await page.locator('#leogoPaymentNoticeOverlay [type=submit]').click();
  await page.locator('#leogoPaymentNoticeOverlay').waitFor({state:'detached'});
  const calls=await page.evaluate(()=>window.calls);assert.equal(calls.length,2);
  assert.match(calls[1].args.p_notes,/Verified amount KES: 50.00/);assert.match(calls[1].args.p_notes,/Verified destination: 999999999/);assert.match(calls[1].args.p_notes,/Verified original payer: \+254700000003/);
  console.log('Health reservation and Admin payment evidence browser checks passed.');
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
