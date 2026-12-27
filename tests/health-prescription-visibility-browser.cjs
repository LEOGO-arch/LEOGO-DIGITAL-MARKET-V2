'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..');
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
(async()=>{
 const browser=await chromium.launch({headless:true});
 try{
   const page=await browser.newPage({viewport:{width:390,height:844}});
   const html=read('index.html'),app=read('js/app.js');
   const start=html.indexOf('<div class="payment-proof-panel health-prescription-panel" id="healthPrescriptionPanel"');
   const end=html.indexOf('<button class="checkout-confirm" id="continueToPayment"',start);
   assert.ok(start>=0&&end>start,'actual shipping-step prescription card missing');
   const sourceStart=app.indexOf('const healthCartRequiresPrescription = () =>');
   const sourceEnd=app.indexOf('const reviewMessage=',sourceStart);
   assert.ok(sourceStart>=0&&sourceEnd>sourceStart);
   await page.setContent('<!doctype html><html><head><style>'+read('css/style.css')+'</style><style>'+read('css/health.css')+'</style></head><body><div id="checkoutShippingStep">'+html.slice(start,end)+'</div></body></html>');
   const panel=page.locator('#healthPrescriptionPanel');
   assert.equal(await panel.isVisible(),false,'initial hidden card must not be overridden by display:grid');
   await page.evaluate(source=>{
     const harness=new Function(`
       let testCart=[];
       const cartItemSource=item=>item.sourceType==='health_medicine'?'health_medicine':'seller';
       const healthPrescriptionPanel=document.getElementById('healthPrescriptionPanel');
       const healthPrescriptionFile=document.getElementById('healthPrescriptionFile');
       const healthPrescriptionFileName=document.getElementById('healthPrescriptionFileName');
       window.leogoAuth={getUser:()=>({id:'synthetic-qa'})};
       ${source}
       return (items,approved=false)=>{
         testCart=items;
         if(approved)rxReview={status:'approved',owner:rxOwner(),key:rxKey(),expires_at:new Date(Date.now()+60000).toISOString(),review_id:'test',prescription_path:'test-file'};
         syncHealthPrescriptionPanel();
         return {required:healthCartRequiresPrescription(),approved:rxCurrent(),hidden:healthPrescriptionPanel.hidden,fileDisabled:healthPrescriptionFile.disabled,submitDisabled:rxSubmit.disabled};
       };`);
     window.applyCart=harness();
   },app.slice(sourceStart,sourceEnd));
   const seller={sourceType:'seller',quantity:1},otc={sourceType:'health_medicine',healthProductId:'otc',quantity:1,requiresPrescription:false},rx={sourceType:'health_medicine',healthProductId:'rx',quantity:1,requiresPrescription:true};
   for(const cart of [[],[seller],[otc]]){
     const state=await page.evaluate(items=>window.applyCart(items),cart);
     assert.equal(state.required,false);assert.equal(state.hidden,true);assert.equal(state.fileDisabled,true);assert.equal(state.submitDisabled,true);
     assert.equal(await panel.isVisible(),false,'non-prescription cart must hide the entire card');
   }
   for(const cart of [[rx],[rx,otc],[rx,seller]]){
     const state=await page.evaluate(items=>window.applyCart(items),cart);
     assert.equal(state.required,true);assert.equal(state.hidden,false);assert.equal(state.fileDisabled,false);
     assert.equal(await panel.isVisible(),true,'a prescription-required item must always show pharmacist review');
   }
   const approved=await page.evaluate(item=>window.applyCart([item],true),rx);
   assert.equal(approved.approved,true);assert.equal(approved.submitDisabled,true);
   const changed=await page.evaluate(item=>window.applyCart([{...item,quantity:2}]),rx);
   assert.equal(changed.approved,false);assert.equal(changed.submitDisabled,false);
   assert.equal(await panel.isVisible(),true);
   const removed=await page.evaluate(item=>window.applyCart([item]),seller);
   assert.equal(removed.approved,false);assert.equal(await panel.isVisible(),false,'removing last Rx item must immediately hide review card');
   assert.match(app,/healthPrescriptionHold=cartReady&&healthCartRequiresPrescription\(\)&&!rxCurrent\(\)/,'payment must remain held for prescription items');
   console.log('Prescription checkout visibility browser checks passed.');
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
