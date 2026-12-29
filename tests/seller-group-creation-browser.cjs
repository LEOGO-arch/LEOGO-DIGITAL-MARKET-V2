'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..');
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try{
  const page=await browser.newPage({viewport:{width:390,height:844}});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  const html=read('partner/index.html'),src=read('partner/partner.js');
  const st=html.indexOf('<form id="sellerProductForm"'),en=html.indexOf('</form>',st);
  assert.ok(st>=0&&en>st);
  await page.setContent('<body><main><div id="sellerShell"><nav></nav><div class="seller-content">'+html.slice(st,en+7).replace('class="panel product-form" hidden','class="panel product-form"')+'<div id="sellerProductSaveNotice"></div><div id="sellerProductList"></div></div></div></main></body>');
  await page.evaluate(()=>{
    window.calls=[];window.events=0;window.cleaned=0;window.startedUploads=0;window.failSave=true;
    window.leogoRouteDelivery={sellerPayload:()=>({county_code:'QA',sub_county_code:'QA-1',weight_min_kg:1,weight_max_kg:2,length_cm:20,width_cm:10,height_cm:10})};
    window.leogoPublicImages={mediaPaths:x=>x};
    window.mockSellerClient={
      auth:{getSession:async()=>({data:{session:{user:{id:'qa-seller'}}}}),onAuthStateChange:()=>({})},
      from:()=>({select:async()=>({data:[]})}),
      storage:{from:()=>({remove:async paths=>{window.cleaned+=paths.length;return {data:[]};}})},
      rpc:async(name,args)=>{
        window.calls.push({name,args});
        if(name==='seller_get_own_account')return {data:{application_status:'approved'}};
        if(name==='seller_save_product_and_fulfilment'){
          if(window.failSave)return {error:{message:'QA Atomic campaign save rejected',code:'23514'}};
          return {data:{product_id:'qa-product',campaign_id:'qa-campaign',variant_count:0,group_approval_status:'pending'}};
        }
        if(name==='seller_list_group_orders')return {data:[{id:'qa-campaign',product_id:'qa-product',product_name:'QA Group Item',campaign_reference:'QA-GRP',status:'collecting_orders',group_approval_status:'pending',product_approval_status:'pending',minimum_quantity:3,quantity_committed:0,participant_count:0,customer_unit_price_kes:120,delivery_lead_days:5}]};
        return {data:[]};
      }
    };
    window.supabase={createClient:()=>window.mockSellerClient};
    document.addEventListener('leogo:seller-product-saved',()=>window.events++);
  });
  await page.addScriptTag({path:path.join(root,'partner/shipping-moq.js')});
  const start=src.indexOf("$('#sellerProductForm').addEventListener('submit',async e=>");
  const end=src.indexOf('/* SERVICE PROVIDER MODULE',start);
  assert.ok(start>=0&&end>start);
  const helpers=src.slice(src.indexOf('let sellerWrite=null;'),src.indexOf('// Persist only a section name'));
  await page.evaluate(({source,helpers})=>{
    new Function(`
      const $=s=>document.querySelector(s);
      const seller={application_status:'approved'}, editingProduct=null, categories=[],subcategories=[];
      const client=window.mockSellerClient;
      const currentUser={id:'qa-seller'},activeRole='seller';
      const sellerTransientError=error=>error?.message==='Failed to fetch';
      ${helpers}
      const status=(el,message)=>{el.textContent=message;};
      const uploadImage=async()=>{window.startedUploads++;return 'qa-test-image.png';};
      const loadProducts=async()=>[{id:'qa-product'}];const openSellerView=()=>{};const resetProductForm=()=>{document.querySelector('#sellerProductForm').hidden=true;};
      ${source}
    `)();
  },{source:src.slice(start,end),helpers});
  await page.locator('#productName').fill('QA Group Item');
  await page.locator('#productDetails').fill('QA test description');
  await page.locator('#productCategory').selectOption({label:'GROCERIES'});
  await page.locator('#productPrice').fill('100');
  await page.locator('#productQuantity').fill('20');
  await page.locator('#productMainImage').setInputFiles({name:'qa.png',mimeType:'image/png',buffer:Buffer.from('QA synthetic image')});
  await page.locator('#productGroupEnabled').check();
  await page.locator('#productMoqMinimum').fill('3');
  await page.locator('#productMoqMaximum').fill('20');
  const date=(days)=>new Date(Date.now()+days*86400000).toISOString().slice(0,16);
  await page.locator('#groupOpening').fill(date(-1));await page.locator('#groupClosing').fill(date(1));
  await page.locator('#groupUnitPrice').fill('120');
  await page.locator('#groupDeliveryDays').fill('5');
  await page.locator('#productHasVariants').check();
  await page.evaluate(()=>document.querySelector('#sellerProductForm').dispatchEvent(new SubmitEvent('submit',{cancelable:true,bubbles:true})));
  await page.waitForFunction(()=>document.querySelector('#productFormStatus').textContent.includes('one clearly identified item'));
  assert.equal(await page.evaluate(()=>window.startedUploads),0);
  await page.locator('#productHasVariants').uncheck();
  await page.evaluate(()=>document.querySelector('#sellerProductForm').dispatchEvent(new SubmitEvent('submit',{cancelable:true,bubbles:true})));
  await page.waitForFunction(()=>document.querySelector('#productFormStatus').textContent.includes('QA Atomic campaign save rejected'));
  assert.equal(await page.evaluate(()=>window.events),0);
  assert.equal(await page.evaluate(()=>document.querySelector('#sellerProductForm').hidden),false);
  assert.equal(await page.evaluate(()=>window.cleaned),1);
  await page.evaluate(()=>{window.failSave=false;document.querySelector('#sellerProductForm').dispatchEvent(new SubmitEvent('submit',{cancelable:true,bubbles:true}));});
  await page.waitForFunction(()=>window.events===1&&document.querySelector('#sellerProductForm').hidden);
  const calls=await page.evaluate(()=>window.calls.filter(x=>x.name.startsWith('seller_save_product')));
  assert.equal(calls.length,2);
  assert.ok(calls.every(x=>x.name==='seller_save_product_and_fulfilment'));
  assert.equal(calls[1].args.p_product.product_name,'QA Group Item');
  assert.equal(calls[1].args.p_product.delivery_package.weight_max_kg,2);
  assert.equal(calls[1].args.p_campaign.customer_unit_price_kes,120);
  assert.equal(calls[1].args.p_campaign.delivery_lead_days,5);
  assert.equal(calls[1].args.p_shipping.moq_minimum_quantity,3);
  assert.match(await page.locator('#sellerProductSaveNotice').textContent(),/Group Order settings saved together/);
  await page.locator('#openSellerGroupOrders').click();
  await page.waitForFunction(()=>document.querySelector('#sellerGroupOrderList').textContent.includes('Publication: pending'));

  const admin=await browser.newPage();admin.on('pageerror',e=>errors.push(e.message));
  await admin.setContent('<body><nav class="admin-nav"><button data-admin-view="orders">Orders</button></nav><main class="admin-main"></main></body>');
  await admin.evaluate(()=>{
    window.calls=[];window.confirm=()=>true;window.prompt=()=> 'QA review';
    window.campaign={id:'qa-campaign',campaign_reference:'QA-GRP',product_name:'QA Group Item',seller_name:'QA Seller',status:'collecting_orders',group_approval_status:'pending',product_approval_status:'pending',minimum_quantity:3,quantity_committed:0,remaining_quantity:3,participant_count:0,amount_paid_kes:0,amount_committed_kes:0,customer_unit_price_kes:120,refund_status:'not_required',participants:[]};
    window.leogoAdminDb={auth:{getSession:async()=>({data:{session:{user:{id:'qa-admin'}}}}),onAuthStateChange:()=>({})},rpc:async(name,args)=>{
      window.calls.push({name,args});
      if(name==='admin_list_group_orders')return {data:[window.campaign]};
      if(name==='admin_review_group_campaign'){window.campaign.group_approval_status='approved';return {data:{ok:true}};}
      return {data:[]};
    }};
  });
  await admin.addScriptTag({path:path.join(root,'admin/shipping-moq.js')});
  await admin.locator('#openGroupOrderAdmin').click();
  const approve=admin.locator('[data-group-review=qa-campaign][data-group-decision=approve]');
  await approve.waitFor();
  assert.equal(await approve.isDisabled(),true);
  assert.match(await admin.locator('#adminGroupOrderList').textContent(),/Approve the base product in Approval Center first/);
  await admin.evaluate(()=>{window.campaign.product_approval_status='approved';});
  await admin.locator('#refreshAdminGroups').click();
  await admin.waitForFunction(()=>{const b=document.querySelector('[data-group-review][data-group-decision=approve]');return b&&!b.disabled});
  await approve.click();
  await admin.waitForFunction(()=>window.calls.some(c=>c.name==='admin_review_group_campaign'));
  assert.deepEqual(await admin.evaluate(()=>window.calls.find(c=>c.name==='admin_review_group_campaign').args),{p_campaign_id:'qa-campaign',p_decision:'approve',p_notes:'QA review'});
  await admin.waitForFunction(()=>document.querySelector('#adminGroupOrderList').textContent.includes('Group publication: approved'));
  assert.deepEqual(errors,[]);
  console.log('Seller-to-Group Order browser checks passed: pre-upload validation, one atomic RPC, rollback UI, publication status, base product approval gate and Admin campaign review.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
