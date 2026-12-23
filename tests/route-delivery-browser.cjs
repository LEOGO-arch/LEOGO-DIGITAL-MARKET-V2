'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..');
const artifacts=process.env.LEOGO_BROWSER_ARTIFACTS||path.join(root,'.artifacts/route-delivery');
fs.mkdirSync(artifacts,{recursive:true});
const counties=[{code:'030',name:'Nairobi'},{code:'041',name:'Siaya'}];
const subs=[{code:'03001',county_code:'030',name:'Westlands'},{code:'04101',county_code:'041',name:'Bondo'}];
async function mock(page){
 await page.evaluate(({counties,subs})=>{
 window.calls=[];window.rejectSave=false;window.rejectPackage=false;window.packageDelay=0;
 const db={from(table){const result={data:table==='kenya_counties'?counties:subs,error:null};return {select(){return this},eq(){return this},order(){return Promise.resolve(result)}}},rpc:async(name,args)=>{
 window.calls.push({name,args});
 if(name==='seller_get_product_package'){if(window.packageDelay)await new Promise(r=>setTimeout(r,window.packageDelay));return window.rejectPackage?{error:{message:'Permission denied'}}:{data:{county_code:'041',sub_county_code:'04101',weight_min_kg:1,weight_max_kg:3,length_cm:100,width_cm:50,height_cm:20}};}
 if(name==='public_route_delivery_quote')return {data:{applies:true,delivery_fee_kes:600,dispatch_counties:['Nairobi'],min_minutes:1440,max_minutes:2880}};
 if(name==='admin_list_delivery_routes')return {data:[]};
 if(name==='admin_save_delivery_route')return window.rejectSave?{error:{message:'Unauthorized route update'}}:{data:args.p_route};
 return {data:null};
 },auth:{getSession:async()=>({data:{session:{user:{id:'test'}}}}),onAuthStateChange:()=>({})}};
 window.leogoPartnerClient=db;window.leogoAuth={client:db};window.leogoAdminDb=db;
 },{counties,subs});
}

// Render the actual seller form and actual CSS, with only authenticated API calls mocked.
// No production account, product, file or server state is used.
async function sellerProductLayout(browser,viewport){
 const page=await browser.newPage({viewport});
 const errors=[];page.on('pageerror',e=>errors.push(e.message));
 const read=p=>fs.readFileSync(path.join(root,p),'utf8');
 const html=read('partner/index.html'),start=html.indexOf('<form id="sellerProductForm"'),end=html.indexOf('</form>',start)+7;
 assert.ok(start>=0&&end>start);
 const form=html.slice(start,end).replace('class="panel product-form" hidden','class="panel product-form"');
 await page.route('https://seller-layout.test/**',async route=>{
   if(route.request().url().endsWith('shipping-moq.css?v=seller-zone-minimum-1'))return route.fulfill({contentType:'text/css',body:read('css/shipping-moq.css')});
   return route.fulfill({contentType:'text/html',body:'<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>'+read('partner/partner.css')+'</style><style>'+read('css/shipping-moq.css')+'</style></head><body><main style="max-width:1100px;margin:0 auto;padding:12px"><div hidden><select id="sellerCounty"><option selected value="030">Nairobi</option></select><select id="sellerSubCounty"><option selected value="03001">Westlands</option></select></div><div class="seller-content">'+form+'</div></main></body></html>'});
 });
 await page.goto('https://seller-layout.test/form');
 await mock(page);
 await page.evaluate(()=>{window.supabase={createClient:()=>window.leogoPartnerClient};});
 await page.addScriptTag({path:path.join(root,'partner/draft-recovery.js')});
 await page.addScriptTag({path:path.join(root,'partner/shipping-moq.js')});
 await page.addScriptTag({path:path.join(root,'js/route-delivery.js')});
 await page.waitForFunction(()=>document.querySelector('#routePackage_county_code')?.options.length===3);
 const sections=await page.locator('#sellerProductForm .seller-product-step').evaluateAll(nodes=>nodes.map(node=>node.id));
 assert.deepEqual(sections,['sellerProductBasics','sellerProductPricing','sellerProductPhotos','sellerProductDispatch','sellerProductSelling','sellerProductPublish']);
 for(const [field,group] of Object.entries({productName:'sellerProductBasics',productCategory:'sellerProductBasics',productSubcategory:'sellerProductBasics',productDetails:'sellerProductBasics',productPrice:'sellerProductPricing',productQuantity:'sellerProductPricing',productUnit:'sellerProductPricing',variantSection:'sellerProductPricing',productMainImage:'sellerProductPhotos',productGallery:'sellerProductPhotos',routePackageFields:'sellerProductDispatch',productShippingFields:'sellerProductSelling',productLpp:'sellerProductPublish',productListingStatus:'sellerProductPublish'})){
   assert.equal(await page.locator('#'+group+' #'+field).count(),1,field+' misplaced or duplicated');
 }
 assert.equal(await page.locator('#sellerProductDraftTools [data-draft-save]').count(),1);
 assert.equal(await page.locator('#sellerProductForm button[type=submit]').count(),1);
 assert.equal(await page.locator('#productInternationalFields').isVisible(),false);
 assert.equal(await page.locator('#productMoqFields').isVisible(),false);
 assert.equal(await page.locator('#groupCampaignFields').isVisible(),false);
 await page.locator('#productName').fill('Fixture product');
 await page.locator('#productPrice').fill('120');
 await page.locator('#productQuantity').fill('20');
 await page.locator('#productDetails').fill('One packaged test item; not submitted.');
 await page.locator('#routePackage_county_code').selectOption('041');
 await page.locator('#routePackage_sub_county_code').selectOption('04101');
 for(const [key,value] of Object.entries({weight_min_kg:'1',weight_max_kg:'2',length_cm:'100',width_cm:'50',height_cm:'20'}))await page.locator('#routePackage_'+key).fill(value);
 const pkg=await page.evaluate(()=>window.leogoRouteDelivery.sellerPayload());
 assert.equal(pkg.county_code,'041');assert.equal(pkg.sub_county_code,'04101');assert.equal(pkg.volume_m3,0.1);
 assert.match(await page.locator('#routePackageVolume').textContent(),/0.1 m³/);
 assert.equal(await page.evaluate(()=>window.leogoProductModes.shippingPayload().local_available),true);
 await page.locator('[data-draft-save]').click();
 await page.evaluate(()=>{document.getElementById('productName').value='Edited without saving';document.getElementById('routePackage_length_cm').value='99';});
 await page.locator('[data-draft-restore]').click();
 assert.equal(await page.locator('#productName').inputValue(),'Fixture product');
 assert.equal(await page.locator('#routePackage_length_cm').inputValue(),'100');
 // Mobile and desktop screenshot evidence for the default local form.
 await page.screenshot({path:path.join(artifacts,'seller-product-form-'+viewport.width+'.png'),fullPage:true});
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,'default seller form horizontal overflow');
 await page.locator('#productInternationalEnabled').check();
 assert.equal(await page.locator('#productInternationalFields').isVisible(),true);
 await page.locator('#internationalOriginCountry').fill('Test country');
 await page.locator('#internationalItemPrice').fill('100');
 await page.locator('#internationalCenterFee').fill('40');
 await page.locator('#internationalDuration').fill('2');
 await page.locator('#productMoqEnabled').check();
 await page.locator('#productMoqMinimum').fill('3');
 await page.locator('#productGroupEnabled').check();
 assert.equal(await page.locator('#groupCampaignFields').isVisible(),true);
 await page.locator('#groupOpening').fill('2027-01-01T10:00');
 await page.locator('#groupClosing').fill('2027-01-02T10:00');
 await page.locator('#groupUnitPrice').fill('110');
 await page.locator('#groupDeliveryDays').fill('7');
 const payload=await page.evaluate(()=>({shipping:window.leogoProductModes.shippingPayload(),campaign:window.leogoProductModes.campaignPayload()}));
 assert.equal(payload.shipping.international_order_enabled,true);
 assert.equal(payload.shipping.moq_minimum_quantity,3);
 assert.equal(payload.campaign.enabled,true);
 assert.equal(payload.campaign.delivery_lead_days,7);
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,'expanded seller form horizontal overflow');
 await page.screenshot({path:path.join(artifacts,'seller-product-optional-'+viewport.width+'.png'),fullPage:true});
 assert.deepEqual(errors,[]);
 await page.close();
 console.log('Organized Seller Add Product browser checks passed: '+viewport.width+'px, required fields, local draft, dispatch payload, optional selling controls, no overflow.');
}
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try{
 for(const viewport of [{width:390,height:844},{width:1440,height:900}]){
 const page=await browser.newPage({viewport});const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.setContent('<!doctype html><html><head><style>*{box-sizing:border-box}body{font:16px Arial;margin:12px}label{display:grid;gap:5px}input,select{max-width:100%;min-height:34px}.form-grid{display:grid;gap:10px;grid-template-columns:repeat(auto-fit,minmax(min(100%,200px),1fr))}fieldset{min-width:0}button{min-height:35px}</style></head><body><select id="sellerCounty"><option value="030" selected>Nairobi</option></select><select id="sellerSubCounty"><option value="03001" selected>Westlands</option></select><form id="sellerProductForm"><div class="product-actions"><button type="submit">Save product</button></div></form><select id="checkoutCounty"><option value="041">Siaya</option></select><select id="checkoutDeliveryZone"><option value="outside">Outside town</option></select><article data-live-product-card="test-product"><button data-product-details-toggle>Details</button><div data-product-details></div></article></body></html>');
 await mock(page);await page.addScriptTag({path:path.join(root,'js/route-delivery.js')});
 await page.waitForFunction(()=>document.querySelector('#routePackage_county_code')?.options.length===3);
 for(const [key,value] of Object.entries({weight_min_kg:'1',weight_max_kg:'2',length_cm:'100',width_cm:'50',height_cm:'20'}))await page.locator('#routePackage_'+key).fill(value);
 assert.match(await page.locator('#routePackageVolume').textContent(),/0.1 m³/);
 assert.equal((await page.evaluate(()=>window.leogoRouteDelivery.sellerPayload())).volume_m3,0.1);
 await page.locator('#routePackage_weight_max_kg').fill('0.5');
 await page.locator('#sellerProductForm button').click();assert.match(await page.locator('#routePackageStatus').textContent(),/Maximum weight/);
 await page.evaluate(()=>{window.packageDelay=100;document.dispatchEvent(new CustomEvent('leogo:seller-product-editing',{detail:{productId:'product-one'}}));});
 assert.equal(await page.evaluate(()=>{try{window.leogoRouteDelivery.sellerPayload();return false}catch(e){return /still loading/.test(e.message)}}),true);
 await page.waitForFunction(()=>document.querySelector('#routePackage_county_code').value==='041');
 assert.equal(await page.locator('#routePackage_sub_county_code').inputValue(),'04101');
 await page.evaluate(()=>{window.packageDelay=0;window.rejectPackage=true;document.dispatchEvent(new CustomEvent('leogo:seller-product-editing',{detail:{productId:'forbidden'}}));});
 await page.waitForFunction(()=>document.querySelector('#routePackageStatus').textContent.includes('Permission denied'));
 assert.equal(await page.evaluate(()=>{try{window.leogoRouteDelivery.sellerPayload();return false}catch(e){return /could not load/.test(e.message)}}),true);
 await page.evaluate(()=>document.querySelector('#sellerProductForm').reset());
 await page.waitForFunction(()=>!document.querySelector('#routePackageFields').disabled);
 await page.locator('[data-product-details-toggle]').click();await page.waitForFunction(()=>document.querySelector('[data-route-delivery-quote]')?.textContent.includes('KSh 600'));
 assert.match(await page.locator('[data-route-delivery-quote]').textContent(),/1–2 days.*Expected arrival/);
 await page.evaluate(()=>{const zone=document.querySelector('#checkoutDeliveryZone');zone.add(new Option('Pickup','pickup'));zone.value='pickup';});
 await page.locator('[data-product-details-toggle]').click();
 await page.waitForFunction(()=>window.calls.filter(c=>c.name==='public_route_delivery_quote').length>=2);
 assert.equal((await page.evaluate(()=>window.calls.filter(c=>c.name==='public_route_delivery_quote').at(-1))).args.p_delivery_zone,'outside','Product quote uses selected county rather than an unselected pickup station');
 await page.screenshot({path:path.join(artifacts,'route-seller-'+viewport.width+'.png'),fullPage:true});
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 // Admin uses the actual module with real controls and mocked authenticated RPCs.
 await page.setContent('<!doctype html><html><head><style>*{box-sizing:border-box}body{font:16px Arial;margin:12px}.form-grid{display:grid;gap:12px;grid-template-columns:repeat(auto-fit,minmax(min(100%,220px),1fr))}label{display:grid;min-width:0}input,select{min-height:35px;max-width:100%}button{min-height:36px}form,section{min-width:0}</style></head><body><div data-settings-content="fees"></div></body></html>');
 await mock(page);await page.addScriptTag({path:path.join(root,'admin/route-delivery.js')});
 await page.waitForFunction(()=>document.querySelector('[name="origin_county_code"]')?.options.length===3);
 await page.locator('[name="origin_county_code"]').selectOption('030');await page.locator('[name="destination_county_code"]').selectOption('041');
 await page.locator('[name="min_minutes"]').fill('1440');await page.locator('[name="max_minutes"]').fill('2880');
 for(const row of await page.locator('.route-delivery-band').all()){await row.locator('[name="max_value"]').fill('100');await row.locator('[name="charge_kes"]').fill('600');}
 await page.locator('#routeDeliveryForm [type="submit"]').click();await page.waitForFunction(()=>document.querySelector('#routeDeliveryAdminStatus').textContent.includes('saved and audited'));
 const call=await page.evaluate(()=>window.calls.find(c=>c.name==='admin_save_delivery_route'));assert.equal(call.args.p_route.bands.length,2);assert.equal(call.args.p_route.origin_county_code,'030');assert.equal(call.args.p_route.max_minutes,2880);
 await page.evaluate(()=>window.rejectSave=true);await page.locator('#routeDeliveryForm [type="submit"]').click();await page.waitForFunction(()=>document.querySelector('#routeDeliveryAdminStatus').textContent.includes('Unauthorized route update'));
 await page.screenshot({path:path.join(artifacts,'route-admin-'+viewport.width+'.png'),fullPage:true});
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 assert.deepEqual(errors,[]);await page.close();
 await sellerProductLayout(browser,viewport);
 console.log('Route delivery browser smoke passed: '+viewport.width+'x'+viewport.height+' seller validation/edit race/error/reset/volume, customer quote, admin success/rejection, no horizontal overflow.');
 }
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1});
