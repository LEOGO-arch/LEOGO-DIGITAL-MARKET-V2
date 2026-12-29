'use strict';
const assert=require('node:assert/strict');
const path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..');
(async()=>{
 const browser=await chromium.launch({headless:true,executablePath:process.env.LEOGO_CHROMIUM_EXECUTABLE||undefined,args:['--no-sandbox']});
 try{
  const page=await browser.newPage({viewport:{width:390,height:844}});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.setContent('<body><main id="catalogue"></main><section data-customer-panel="orders"></section></body>');
  await page.evaluate(()=>{
   window.calls=[];window.confirm=()=>true;window.alert=()=>{};
   const campaign={id:'qa-campaign',campaign_reference:'QA-GROUP',status:'collecting_orders',minimum_quantity:5,maximum_quantity:10,quantity_committed:1,customer_unit_price_kes:100,opening_at:new Date(Date.now()-86400000).toISOString(),closing_at:new Date(Date.now()+86400000).toISOString(),close_policy:'deadline'};
   window.catalogue=[{id:'qa-product',product_name:'QA Group Rice',group_campaign:campaign,shipping_profile:{origin_country:'Kenya',distribution_center:'QA Center'}}];
   window.participation={...campaign,status:'ready_pickup',campaign_id:'qa-campaign',participation_id:'qa-part',product_name:'QA Group Rice',quantity:2,amount_kes:200,payment_status:'verified_paid',refund_status:'not_required',origin:{distribution_center:'QA Center'}};
   window.destination={id:'qa-till',display_name:'QA LEOGO TILL',till_number:'999999',business_name:'QA ONLY'};
   window.reservations=[];
   const client={auth:{getUser:async()=>({data:{user:{id:'qa-customer'}}})},rpc:async(name,args)=>{
     window.calls.push({name,args});
     if(name==='customer_marketplace_catalogue')return {data:window.catalogue};
     if(name==='customer_list_group_orders')return {data:[window.participation]};
     if(name==='customer_list_group_payment_reservations')return {data:window.reservations};
     if(name==='customer_reserve_group_order')return window.destination
       ?{data:{id:'qa-reservation',quantity:args.p_quantity,amount_kes:100*args.p_quantity,expires_at:new Date(Date.now()+60000).toISOString(),destination:window.destination}}
       :{error:{message:'Official Till unavailable. Do not pay.'}};
     if(name==='customer_confirm_group_receipt'){window.participation.customer_confirmed_at=new Date().toISOString();return {data:{ok:true}};}
     if(name==='customer_submit_group_reservation_payment'){
       if(args.p_reservation_id==='expired'){
         window.reservations[0].status='reported';
         return {data:{status:'reported'}};
       }
       return {data:{status:'joined'}};
     }
     return {data:[]};
   }};
   window.supabase={createClient:()=>client};
  });
  await page.addScriptTag({path:path.join(root,'js/shipping-moq.js')});
  await page.locator('[data-join-group="qa-campaign"]').click();
  assert.equal(await page.locator('#groupJoinForm button[type=submit]').isVisible(),false);
  assert.doesNotMatch(await page.locator('#groupPaymentDestination').textContent(),/999999/);
  await page.locator('#groupJoinQuantity').fill('2');
  await page.getByRole('button',{name:'Reserve units'}).click();
  await page.waitForFunction(()=>document.querySelector('#groupPaymentDestination')?.textContent.includes('999999'));
  assert.deepEqual(await page.evaluate(()=>window.calls.find(x=>x.name==='customer_reserve_group_order').args),
    {p_campaign_id:'qa-campaign',p_quantity:2});
  assert.equal(await page.locator('#groupJoinQuantity').isDisabled(),true);
  assert.match(await page.locator('#groupJoinTotal').textContent(),/KSh 200/);
  await page.locator('#groupJoinPaymentReference').fill('QA-PAY-123');
  await page.locator('#groupJoinForm button[type=submit]').click();
  await page.waitForFunction(()=>window.calls.some(x=>x.name==='customer_submit_group_reservation_payment'));
  assert.deepEqual(await page.evaluate(()=>window.calls.find(x=>x.name==='customer_submit_group_reservation_payment').args),
    {p_reservation_id:'qa-reservation',p_payment_reference:'QA-PAY-123'});
  await page.waitForFunction(()=>document.querySelector('#groupJoinModal').hidden);
  await page.locator('[data-group-confirm-receipt="qa-part"]').click();
  await page.waitForFunction(()=>window.calls.some(x=>x.name==='customer_confirm_group_receipt'));
  await page.waitForFunction(()=>!document.querySelector('[data-group-confirm-receipt="qa-part"]'));
  assert.match(await page.locator('#customerGroupOrderList').textContent(),/Your handoverConfirmed/);
  await page.evaluate(()=>{window.destination=null;});
  await page.locator('[data-join-group="qa-campaign"]').click();
  await page.getByRole('button',{name:'Reserve units'}).click();
  await page.getByText('Official Till unavailable. Do not pay.',{exact:true}).waitFor();
  assert.equal(await page.locator('#groupJoinForm button[type=submit]').isVisible(),false);
  await page.locator('#groupJoinForm button[data-close-group]').first().click();
  await page.evaluate(()=>{window.catalogue[0].group_campaign.closed_at=new Date().toISOString();});
  await page.locator('#refreshGroupMarketplace').click();
  await page.getByText('Group joining unavailable',{exact:true}).waitFor();
  assert.equal(await page.locator('[data-join-group="qa-campaign"]').count(),0);

  await page.evaluate(()=>{window.reservations=[{id:'expired',campaign_id:'qa-campaign',product_name:'QA Group Rice',
    status:'expired',quantity:1,amount_kes:100,expires_at:new Date(Date.now()-60000).toISOString()}];});
  await page.locator('#refreshCustomerGroups').click();
  await page.getByRole('button',{name:'Report a payment already sent'}).click();
  assert.match(await page.locator('#groupPaymentDestination').textContent(),/Do not send a new payment/);
  await page.locator('#groupJoinPaymentReference').fill('QA-LATE-123');
  await page.locator('#groupJoinForm button[type=submit]').click();
  await page.getByText('Your payment report is in My Group Orders.',{exact:false}).waitFor();
  await page.getByText('Payment reported. Awaiting verification.',{exact:false}).waitFor();

  const admin=await browser.newPage();
  admin.on('pageerror',e=>errors.push(e.message));
  await admin.setContent('<body><nav class="admin-nav"><button data-admin-view="orders">Orders</button></nav><main class="admin-main"></main></body>');
  await admin.evaluate(()=>{
    window.calls=[];window.confirm=()=>true;window.alert=()=>{};window.prompt=()=>window.answers.shift();
    window.answers=[];
    window.exceptions=[{id:'qa-late',status:'reported',product_name:'QA Group Rice',campaign_reference:'QA-GROUP',
      payment_reference:'QA-LATE-123',till_number:'999999',can_verify:true,can_refund:true}];
    window.campaigns=[{id:'qa-camp',campaign_reference:'QA-GROUP',product_name:'QA Rice',seller_name:'QA Seller',status:'moq_reached',minimum_quantity:2,quantity_committed:2,remaining_quantity:0,participant_count:2,amount_paid_kes:200,amount_committed_kes:200,refund_status:'not_required',participants:[{id:'qa-pay',customer_name:'QA Customer',quantity:1,amount_kes:100,payment_method:'till',payment_reference:'QA-PAY-123',payment_status:'submitted',receiving_till:'999999'},{id:'qa-refund',quantity:1,amount_kes:100,payment_method:'till',payment_status:'verified_paid',refund_status:'pending'}]}];
    window.leogoAdminDb={auth:{getSession:async()=>({data:{session:{user:{id:'qa-admin'}}}}),onAuthStateChange:()=>({})},rpc:async(name,args)=>{
      window.calls.push({name,args});
      if(name==='admin_list_group_orders')return {data:window.campaigns};
      if(name==='admin_list_group_payment_exceptions')return {data:window.exceptions};
      if(name==='admin_review_group_payment_exception'&&args.p_action==='verify'){
        window.exceptions[0].status='refund_due';window.exceptions[0].paid_amount_kes=100;
      }
      return {data:[]};
    }};
  });
  await admin.addScriptTag({path:path.join(root,'admin/shipping-moq.js')});
  await admin.locator('#openGroupOrderAdmin').click();
  await admin.getByText('QA Rice',{exact:true}).waitFor();
  await admin.locator('summary').click();
  assert.match(await admin.locator('.shipping-participants').textContent(),/Expected Till 999999/);
  await admin.evaluate(()=>{window.answers=['QA-PAY-123','100','999999','0700000001','2026-12-27 22:00','QA note'];});
  await admin.locator('[data-payment=qa-pay][data-decision=verify]').click();
  await admin.waitForFunction(()=>window.calls.some(x=>x.name==='admin_review_group_order_payment'));
  const pay=await admin.evaluate(()=>window.calls.find(x=>x.name==='admin_review_group_order_payment').args);
  assert.deepEqual(JSON.parse(pay.p_notes),{reference:'QA-PAY-123',amount:'100',till_number:'999999',payer_phone:'0700000001',received_at:'2026-12-27T22:00:00+03:00',notes:'QA note'});
  await admin.waitForFunction(()=>document.querySelector('#adminGroupOrderList details')&&!document.querySelector('#adminGroupOrderList details').open);
  await admin.locator('summary').click();
  await admin.evaluate(()=>{window.answers=['QA-REFUND-1','100','0700000001','2026-12-27 22:05','QA refund'];});
  await admin.locator('[data-refund=qa-refund]').click();
  await admin.waitForFunction(()=>window.calls.some(x=>x.name==='admin_complete_group_order_refund'));
  const refund=await admin.evaluate(()=>window.calls.find(x=>x.name==='admin_complete_group_order_refund').args);
  assert.equal(refund.p_reference,'QA-REFUND-1');
  assert.deepEqual(JSON.parse(refund.p_notes),{amount:'100',recipient_phone:'0700000001',refunded_at:'2026-12-27T22:05:00+03:00',notes:'QA refund'});
  await admin.evaluate(()=>{window.answers=['80','QA agreed seller net'];});
  await admin.locator('[data-action=confirm]').click();
  await admin.waitForFunction(()=>window.calls.some(x=>x.name==='admin_manage_group_order'&&x.args.p_action==='confirm'));
  assert.equal(await admin.evaluate(()=>window.calls.find(x=>x.name==='admin_manage_group_order'&&x.args.p_action==='confirm').args.p_value),'80');
  await admin.evaluate(()=>{window.answers=['QA-LATE-123','100','999999','0700000001','2026-12-27 22:00','Independent Till receipt'];});
  await admin.getByRole('button',{name:'Verify received payment'}).click();
  await admin.getByRole('button',{name:'Record completed refund'}).waitFor();
  await admin.evaluate(()=>{window.answers=['QA-LATE-REFUND','100','0700000001','2026-12-27 22:05','Refund recorded'];});
  await admin.getByRole('button',{name:'Record completed refund'}).click();
  await admin.waitForFunction(()=>window.calls.some(x=>x.name==='admin_review_group_payment_exception'&&x.args.p_action==='refund'));
  const review=await admin.evaluate(()=>window.calls.filter(x=>x.name==='admin_review_group_payment_exception').map(x=>x.args));
  assert.deepEqual(review.map(x=>x.p_action),['verify','refund']);
  assert.equal(review[1].p_evidence.phone,'0700000001');
  assert.deepEqual(errors,[]);
  console.log('Group Order browser safety passed: Till display, secure join, closed state, individual handover, exact payment and refund evidence, explicit seller net.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
