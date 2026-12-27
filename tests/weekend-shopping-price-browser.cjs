'use strict';
const assert=require('node:assert/strict'),path=require('node:path'),fs=require('node:fs');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..');
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try{
  const page=await browser.newPage();
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  page.on('dialog',d=>d.accept());
  await page.setContent('<body data-weekend-test="customer"><div id="cartShellItems"><input id="weekendTestQty" value="2"></div></body>');
  await page.evaluate(()=>{
   window.calls=[];window.quote={cycle_id:'cycle-a',revision:'rev1',status:'funding',items_total_kes:2800,delivery_fee_kes:150,service_fee_kes:50,amount_due_kes:3000,verified_paid_kes:1500,carried_in_kes:0,pending_kes:0,claimable_kes:1500,surplus_kes:0,items:[{name:'QA Rice',quantity:2,customer_unit_kes:1400}]};
   window.plans=[{id:'plan-a',cadence:'weekly',weekend_shopping_cycles:[{id:'cycle-a',cycle_no:1,delivery_date:'2027-01-02',status:'funding'},{id:'cycle-b',cycle_no:2,delivery_date:'2027-01-09',status:'funding'}]}];
   window.surplus=[];
   const client={auth:{getSession:async()=>({data:{session:{user:{id:'qa'}}}})},from:()=>({select(){return this},order(){return this},limit:async()=>({data:window.plans})}),
    rpc:async(name,args)=>{window.calls.push({name,args});if(name==='public_weekend_shopping_available')return {data:true};if(name==='customer_refresh_weekend_price')return args.p_cycle_id==='cycle-a'?{data:window.quote}:{data:{...window.quote,cycle_id:'cycle-b',revision:'rev-b',status:'funding',verified_paid_kes:0,amount_due_kes:3000,claimable_kes:3000,surplus_kes:0}};if(name==='customer_weekend_surplus_status')return {data:window.surplus};if(name==='customer_weekend_reminders')return {data:[]};return {data:{ok:true}};}};
   window.supabase={createClient:()=>client};
  });
  await page.addScriptTag({path:path.join(root,'js/weekend-shopping-staging.js')});
  await page.getByText('Add cart to Weekend Shopping',{exact:true}).click();
  await page.getByText('Remaining:',{exact:false}).first().waitFor();
  assert.match(await page.locator('#weekendStagePlans').textContent(),/Current target: KSh 3,000\.00.*Remaining: KSh 1,500\.00/s);
  await page.evaluate(()=>{window.quote={...window.quote,revision:'rev2',items_total_kes:3000,amount_due_kes:3200,claimable_kes:1700};});
  await page.getByText('Refresh current prices',{exact:true}).click();
  await page.waitForFunction(()=>document.querySelector('#weekendStagePlans').textContent.includes('KSh 1,700.00'));
  await page.locator('[data-amount=cycle-a]').fill('1700');await page.locator('[data-reference=cycle-a]').fill('QA-PAYMENT-01');
  await page.locator('[data-weekend-payment=cycle-a]').click();
  await page.waitForFunction(()=>window.calls.some(c=>c.name==='customer_submit_weekend_payment_v2'));
  const submitted=await page.evaluate(()=>window.calls.find(c=>c.name==='customer_submit_weekend_payment_v2').args);
  assert.equal(submitted.p_quote_revision,'rev2');assert.equal(submitted.p_amount,1700);
  await page.evaluate(()=>{window.quote={...window.quote,revision:'rev3',items_total_kes:2600,amount_due_kes:2800,claimable_kes:0,verified_paid_kes:3000,surplus_kes:200,status:'release_ready'};});
  await page.getByText('Refresh current prices',{exact:true}).click();
  await page.locator('[data-weekend-release=cycle-a]').waitFor();
  assert.match(await page.locator('#weekendStagePlans').textContent(),/Potential surplus after checkout: KSh 200\.00/);
  assert.equal(await page.locator('[data-weekend-payment=cycle-a]').count(),0);
  await page.locator('[data-weekend-release=cycle-a]').click();
  await page.waitForFunction(()=>window.calls.some(c=>c.name==='customer_release_weekend_order_v2'));
  assert.equal(await page.evaluate(()=>window.calls.find(c=>c.name==='customer_release_weekend_order_v2').args.p_quote_revision),'rev3');
  await page.evaluate(()=>{window.plans[0].weekend_shopping_cycles[0]={id:'cycle-a',cycle_no:1,delivery_date:'2027-01-02',status:'released',released_order_id:'QA-ORDER',amount_due_kes:2800,verified_paid_kes:3000};window.surplus=[{cycle_id:'cycle-a',available_kes:200}];});
  await page.getByText('Refresh current prices',{exact:true}).click();
  await page.getByText('Carry forward',{exact:true}).waitFor();
  await page.getByText('Carry forward',{exact:true}).click();
  await page.waitForFunction(()=>window.calls.some(c=>c.name==='customer_dispose_weekend_surplus'));
  const carry=await page.evaluate(()=>window.calls.find(c=>c.name==='customer_dispose_weekend_surplus').args);
  assert.equal(carry.p_target_cycle_id,'cycle-b');
  assert.equal(await page.getByText('Request verified refund',{exact:true}).count(),1);
  const adminPage=await browser.newPage();
  adminPage.on('dialog',d=>d.accept());
  await adminPage.route('https://weekend-qa.test/admin/',route=>route.fulfill({contentType:'text/html',body:'<body data-weekend-test="admin"><main></main></body>'}));
  await adminPage.goto('https://weekend-qa.test/admin/');
  await adminPage.evaluate(()=>{
    window.calls=[];
    window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:{user:{id:'qa-admin'}}}})},rpc:async(name,args)=>{
      window.calls.push({name,args});
      if(name==='admin_weekend_collection_state')return {data:{enabled:false,available:false,can_manage:true,reviewer_count:2,recommended_account_id:'qa-till'}};
      if(name==='admin_weekend_receiving_accounts')return {data:[{id:'qa-till',name:'QA Till',type:'mpesa_till'}]};
      if(name==='admin_list_weekend_ready')return {data:[{cycle_id:'cycle-a',customer:'QA Customer',delivery_date:'2027-01-02',county:'Siaya',delivery_zone:'cbd',status:'funded'}]};
      if(name==='admin_refresh_weekend_price')return {data:{revision:'qa-current-rev',status:'funded',verified_paid_kes:3100,carried_in_kes:0,amount_due_kes:3000,pending_kes:0}};
      if(name==='admin_weekend_shopping_reconciliation')return {data:{total_cycles:1,verified_funding_kes:3100,carried_forward_kes:0,refunds_completed_kes:0,pending_payment_claims_kes:0,release_ready_cycles:0,released_cycles:0,released_seller_subtotals_kes:0}};
      return {data:[]};
    }})};
  });
  await adminPage.addScriptTag({path:path.join(root,'admin/weekend-shopping-staging.js')});
  await adminPage.getByText('Enable test collections',{exact:true}).click();
  await adminPage.waitForFunction(()=>window.calls.some(c=>c.name==='admin_set_weekend_collections'));
  assert.equal(await adminPage.evaluate(()=>window.calls.find(c=>c.name==='admin_set_weekend_collections').args.p_account_id),'qa-till');
  await adminPage.getByText('Authorize current-price checkout',{exact:true}).click();
  await adminPage.waitForFunction(()=>window.calls.some(c=>c.name==='admin_mark_weekend_release_ready_v2'));
  assert.equal(await adminPage.evaluate(()=>window.calls.find(c=>c.name==='admin_mark_weekend_release_ready_v2').args.p_quote_revision),'qa-current-rev');
  const closed=await browser.newPage();
  await closed.setContent('<body><div id="cartShellItems"></div></body>');
  await closed.evaluate(()=>{window.leogoWeekendCartSnapshot=()=>[{productId:'a',quantity:2},{productId:'b',quantity:3}];window.leogoAuth={client:{auth:{getSession:async()=>({data:{session:null}})},rpc:async()=>({data:false})}};});
  await closed.addScriptTag({path:path.join(root,'js/weekend-shopping-staging.js')});
  await closed.waitForFunction(()=>document.querySelector('#weekendShoppingStage')?.hidden===true);
  assert.equal(await closed.getByText('Add cart to Weekend Shopping',{exact:true}).isVisible(),false);
  const live=await browser.newPage();
  await live.setContent('<body><div id="cartShellItems"></div></body>');
  await live.evaluate(()=>{
    window.calls=[];
    window.leogoWeekendCartSnapshot=()=>[{productId:'sku-a',variantId:'v1',quantity:2,price:1},{productId:'sku-b',quantity:3,price:999}];
    window.leogoAuth={client:{auth:{getSession:async()=>({data:{session:{user:{id:'qa-live'}}}})},
      from:()=>({select(){return this},order(){return this},limit:async()=>({data:[]})}),
      rpc:async(name,args)=>{window.calls.push({name,args});if(name==='public_weekend_shopping_available')return {data:true};if(name==='customer_weekend_payment_destination')return {data:{display_name:'QA Till',account_type:'mpesa_till',till_number:'999999'}};return {data:[]};}}};
    window.leogoPayments={renderInstructions:(host,d)=>{host.textContent=d.display_name+' '+d.till_number;}};
  });
  await live.addScriptTag({path:path.join(root,'js/weekend-shopping-staging.js')});
  await live.getByText('Add cart to Weekend Shopping',{exact:true}).click();
  await live.locator('#weekendStageDate').fill(new Date(Date.now()+5*86400000).toISOString().slice(0,10));
  await live.locator('#weekendStageReceiver').fill('QA Receiver');await live.locator('#weekendStagePhone').fill('0700000001');
  await live.locator('#weekendStageCounty').fill('Siaya');await live.locator('#weekendStageSubCounty').fill('Alego Usonga');
  await live.locator('#weekendStageCreate').click();
  await live.waitForFunction(()=>window.calls.some(c=>c.name==='customer_create_weekend_shopping_quoted'));
  const realCart=await live.evaluate(()=>window.calls.find(c=>c.name==='customer_create_weekend_shopping_quoted').args.p_items);
  assert.deepEqual(realCart,[{product_id:'sku-a',variant_id:'v1',quantity:2},{product_id:'sku-b',variant_id:null,quantity:3}]);
  const adminLive=await browser.newPage();
  await adminLive.setContent('<body><section data-admin-panel="weekendshopping"></section></body>');
  await adminLive.evaluate(()=>{
    window.calls=[];let active=false;let onload;
    window.leogoProtectedAdmin={capture:()=>active?{userId:'qa-admin',epoch:1}:null,current:t=>active&&t?.userId==='qa-admin',watch(_p,load,clear){onload=load;clear();}};
    window.activateTestAdmin=()=>{active=true;return onload()};
    window.leogoAdminDb={rpc:async(name,args)=>{window.calls.push({name,args});if(name==='admin_weekend_collection_state')return {data:{enabled:false,available:false,can_manage:true,reviewer_count:2,recommended_account_id:'official-till'}};if(name==='admin_weekend_receiving_accounts')return {data:[{id:'official-till',type:'mpesa_till',name:'LEOGO TILL'}]};return {data:[]};}};
  });
  await adminLive.addScriptTag({path:path.join(root,'admin/weekend-shopping-staging.js')});
  assert.equal(await adminLive.evaluate(()=>window.calls.length),0);
  await adminLive.evaluate(()=>window.activateTestAdmin());
  await adminLive.getByText('Activate live collections',{exact:true}).waitFor();
  assert.equal(await adminLive.locator('#weekendAccountSelect').inputValue(),'official-till');
  assert.equal(await adminLive.locator('#weekendAdminLogin').isVisible(),false);
  const app=fs.readFileSync(path.join(root,'js/app.js'),'utf8');assert.match(app,/window\.leogoWeekendCartSnapshot=\(\)=>testCart\.map/);
  assert.deepEqual(errors,[]);
  console.log('Weekend Shopping browser checks passed: repricing, verified instalments, versioned checkout, surplus options, and closed live entry.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
