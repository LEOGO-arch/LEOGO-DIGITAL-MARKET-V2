'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
const url='https://leogo-session.test/admin/',key='leogo-admin-window-auth-v1';
const admin=read('admin/admin.js'),shipping=read('admin/shipping-moq.js');
// Exercise the actual Admin gate and login handlers, with a synthetic Auth
// adapter and no live network, credentials, user records, or database writes.
const html=read('admin/index.html').replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi,'')
 .replace(/<link\b[^>]*>/gi,'').replace('</body>','<script src="admin.js"></script></body>');
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox'],...(process.env.LEOGO_CHROMIUM_EXECUTABLE?{executablePath:process.env.LEOGO_CHROMIUM_EXECUTABLE}:{})});
 try{
  const context=await browser.newContext();
  await context.route('**/*',async route=>{
   const request=route.request().url();
   if(request===url||request===url+'?fresh=1')return route.fulfill({contentType:'text/html',body:html});
   if(request===url+'admin.js')return route.fulfill({contentType:'text/javascript',body:admin});
   return route.abort();
  });
  await context.addInitScript(()=>{
   if(location.origin!=='https://leogo-session.test')return;
   for(const name of ['leogo-staff-auth-v2','customer-session-fixture','partner-session-fixture']){
    if(!localStorage.getItem(name))localStorage.setItem(name,'preserve-'+name);
   }
   window.qaAuthCalls=[];
   window.supabase={createClient(_url,_key,{auth:options}){
    window.qaOptions=options;
    const storage=options.storage||localStorage,storageKey=options.storageKey;
    const user={id:'qa-admin',email:'admin@example.test'};
    const session={user,access_token:'synthetic-only',refresh_token:'synthetic-only'};
    const fakeAdmin={user_id:user.id,display_name:'QA Admin',role:'staff',status:'active',permissions:['dashboard.read']};
    let listener;
    const auth={
     onAuthStateChange(fn){listener=fn},
     async getSession(){const raw=storage.getItem(storageKey);return {data:{session:raw?JSON.parse(raw):null}}},
     async signInWithPassword({email,password}){
      window.qaAuthCalls.push('password');
      if(email!==user.email||password!=='SyntheticPassword1!')return {error:{message:'Incorrect login'}};
      storage.setItem(storageKey,JSON.stringify(session));listener?.('SIGNED_IN',session);
      return {data:{session,user},error:null};
     },
     async signOut(){storage.removeItem(storageKey);listener?.('SIGNED_OUT',null);return {error:null}}
    };
    return {auth,from(table){return {select(){return this},eq(){return this},maybeSingle:async()=>({data:table==='admin_users'?fakeAdmin:null,error:null})}},
     rpc:async()=>({data:[],error:null}),channel:()=>({on(){return this},subscribe(){return this}}),removeChannel:async()=>{}};
   }};
  });
  const gate=async(page,active)=>{
   await page.waitForFunction(expected=>window.leogoAdminAccess?.().active===expected &&
    document.querySelector('#adminAuthGate').hidden===expected &&
    document.querySelector('#adminApp').hidden!==expected,active);
   assert.equal(await page.evaluate(()=>window.leogoAdminAccess().active),active);
  };
  const signIn=async page=>{
   await page.locator('#adminEmail').fill('admin@example.test');
   await page.locator('#adminPassword').fill('SyntheticPassword1!');
   await page.locator('#adminLoginButton').click();
   await gate(page,true);
  };
  const assertOtherSessions=async page=>{
   for(const name of ['leogo-staff-auth-v2','customer-session-fixture','partner-session-fixture']){
    assert.equal(await page.evaluate(n=>localStorage.getItem(n),name),'preserve-'+name);
   }
   assert.equal(await page.evaluate(k=>localStorage.getItem(k),key),null);
  };
  const page=await context.newPage(),errors=[];
  page.on('pageerror',error=>errors.push(error.message));
  await page.goto(url);await gate(page,false);
  assert.equal(await page.evaluate(()=>window.qaOptions.storageKey),key);
  assert.equal(await page.evaluate(()=>window.qaOptions.autoRefreshToken),true);
  await signIn(page);
  assert.ok(await page.evaluate(k=>sessionStorage.getItem(k),key));
  await assertOtherSessions(page);
  await page.reload();await gate(page,true);
  assert.deepEqual(await page.evaluate(()=>window.qaAuthCalls),[],'Reload must not demand a password');
  // A new independent tab, and a same-origin popup whose sessionStorage may
  // have been copied by the opener, must each show the login gate.
  const newTab=await context.newPage();await newTab.goto(url);await gate(newTab,false);
  const popupPromise=page.waitForEvent('popup');
  await page.evaluate(u=>window.open(u,'_blank'),url);
  const popup=await popupPromise;await gate(popup,false);
  assert.equal(await popup.evaluate(k=>sessionStorage.getItem(k),key),null);
  await popup.close();await newTab.close();
  await gate(page,true);await assertOtherSessions(page);
  // Close the original Admin window and open another in the same browser.
  await page.close();
  const reopened=await context.newPage();await reopened.goto(url);await gate(reopened,false);
  assert.equal(await reopened.evaluate(k=>sessionStorage.getItem(k),key),null);
  await assertOtherSessions(reopened);
  await signIn(reopened);await reopened.locator('#adminLogout').click();await gate(reopened,false);
  assert.equal(await reopened.evaluate(k=>sessionStorage.getItem(k),key),null);
  await reopened.reload();await gate(reopened,false);
  // Fresh navigation in the same tab also rejects a stale Admin session.
  await signIn(reopened);await reopened.goto(url+'?fresh=1');await gate(reopened,false);
  await assertOtherSessions(reopened);
  assert.doesNotMatch(shipping,/createClient|leogo-staff-auth-v2/,'Shipping cannot construct a fallback persistent Admin client');
  assert.deepEqual(errors,[]);
  console.log('Admin window session: credentials required initially and after close, fresh navigation and opener copy; reload and other portal storage preserved.');
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
