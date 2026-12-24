'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
(async()=>{
 const html=read('index.html'),start=html.indexOf('<section class="customer-view" data-customer-panel="premiumaccess">'),end=html.indexOf('<section class="customer-view" data-customer-panel="account">',start);
 assert.ok(start>=0&&end>start);
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try{
  const page=await browser.newPage({viewport:{width:390,height:844}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('https://premium-fixture.test/**',route=>route.fulfill({contentType:'text/html',body:'<!doctype html><html><body>'+html.slice(start,end)+'</body></html>'}));
  await page.goto('https://premium-fixture.test/');
  await page.evaluate(()=>{
   const userA={id:'qa-adult-a',email:'a@example.invalid',user_metadata:{full_name:'User A'}},userB={id:'qa-adult-b',email:'b@example.invalid',user_metadata:{}};
   window.fixture={user:userA,userB,calls:[]};
   sessionStorage.setItem('leogo_premium_18_consent','accepted');sessionStorage.setItem('leogo_premium_18_consent_owner',userA.id);
   const client={
    from(table){let result={data:[],error:null};const a=window.fixture.user.id==='qa-adult-a';
     if(table==='premium_customers')result.data=a?{application_status:'approved',location:'Test town',sex:'Example',age:31,profile_picture_path:'qa-adult-a/qa.jpg'}:null;
     if(table==='premium_customer_private_details')result.data=a?{real_name:'PRIVATE QA NAME A',id_number:'QA00011',phone:'+254700000001',id_document_path:'qa-adult-a/qa.pdf',age_consent:true,responsibility_consent:true,privacy_consent:true}:null;
     if(table==='premium_memberships')result.data=a?{membership_status:'active',ends_at:'2000-01-01T00:00:00Z'}:null;
     return {select(){return this},eq(){return this},order(){return this},limit(){return this},maybeSingle(){return Promise.resolve(result)},then(resolve){return Promise.resolve(result).then(resolve)}};
    },rpc:async(name)=>{window.fixture.calls.push({name,owner:window.fixture.user.id});return {data:name==='premium_customer_profile_directory'?[]:{},error:null};}
   };
   window.leogoAuth={client,getUser:()=>window.fixture.user};
   window.leogoPayments={getDestination:async()=>({data:null,error:null}),paymentNumber:()=>'',renderInstructions:()=>{}};
  });
  await page.addScriptTag({path:path.join(root,'js/premium.js')});
  await page.waitForFunction(()=>document.querySelector('#premiumRealName').value==='PRIVATE QA NAME A');
  assert.equal(await page.locator('#premiumMembershipStatus').textContent(),'Expired');
  assert.equal(await page.locator('#premiumIdDocument').getAttribute('data-existing-path'),'qa-adult-a/qa.pdf');
  await page.evaluate(()=>{
   document.querySelector('#premiumPeerMessageList').textContent='PRIVATE QA CHAT A';
   document.querySelector('#premiumPeerChatModal').hidden=false;
   document.querySelector('#premiumPeerChatMessage').value='PRIVATE QA DRAFT';
   document.querySelector('#premiumPhotoViewer').hidden=false;
   document.querySelector('#premiumPhotoViewerImage').src='data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
   window.fixture.user=window.fixture.userB;
   document.dispatchEvent(new CustomEvent('leogo:authchange',{detail:{user:window.fixture.user}}));
  });
  await page.waitForFunction(()=>document.querySelector('#premiumRealName').value===''&&!document.querySelector('#premiumIdDocument').dataset.existingPath);
  assert.equal(await page.locator('#premiumIdNumber').inputValue(),'');
  assert.equal(await page.locator('#premiumPhone').inputValue(),'');
  assert.equal(await page.locator('#premiumPeerMessageList').textContent(),'');
  assert.equal(await page.locator('#premiumPeerChatMessage').inputValue(),'');
  assert.equal(await page.locator('#premiumPeerChatModal').getAttribute('hidden'),'');
  assert.equal(await page.locator('#premiumPhotoViewer').getAttribute('hidden'),'');
  assert.equal(await page.locator('#premiumPhotoViewerImage').getAttribute('src'),null);
  assert.equal(await page.locator('#premiumIdDocument').getAttribute('required'),'');
  assert.deepEqual(await page.evaluate(()=>[sessionStorage.getItem('leogo_premium_18_consent'),sessionStorage.getItem('leogo_premium_18_consent_owner')]),[null,null]);
  await page.waitForFunction(()=>document.querySelector('#premiumDirectoryAccessBadge').textContent==='18+ consent required');
  assert.equal(await page.evaluate(()=>window.fixture.calls.some(c=>c.owner==='qa-adult-b'&&c.name==='record_premium_access_consent')),false);
  assert.deepEqual(errors,[]);
 }finally{await browser.close();}
 const app=read('js/app.js'),partner=read('partner/partner.js'),partnerHtml=read('partner/index.html'),admin=read('admin/admin.js');
 assert.match(app,/premiumConsentOwnerKey/);assert.match(app,/premiumConsentOwner\(\)!==owner/);
 assert.match(partner,/Profile is hidden until a subscription is active/);assert.match(partner,/Your profile was submitted\. The payment response could not be confirmed/);assert.match(partner,/retry using the same reference\. Do not pay again/);
 assert.match(partnerHtml,/id="premiumPendingBilling"/);assert.match(admin,/Missing ID document/);
 console.log('Premium browser regression passed: account-switch identity, photo/chat cleanup, consent isolation, expiry state and recovery contract.');
})().catch(e=>{console.error(e);process.exitCode=1;});
