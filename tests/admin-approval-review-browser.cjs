'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
const html=read('admin/index.html'), source=read('admin/admin.js');
const start=html.indexOf('<div class="modal" id="approvalReviewModal"');
const end=html.indexOf('<div class="modal" id="sellerRecordModal"',start);
const fnStart=source.indexOf('const openApproval = async'),fnEnd=source.indexOf('const STAFF_PERMISSION_DEFS',fnStart);
assert.ok(start>=0&&end>start&&fnStart>=0&&fnEnd>fnStart);
(async()=>{
 const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
 try{
  for(const width of [390,1024]){
   const page=await browser.newPage({viewport:{width,height:844}});
   const errors=[];page.on('pageerror',e=>errors.push(e.message));
   await page.setContent('<!doctype html><html><body><button id="openWithdrawal">Review withdrawal</button><button id="openProvider">Review provider</button>'+html.slice(start,end)+'</body></html>');
   await page.addScriptTag({content:`
     const $=(q,root=document)=>root.querySelector(q), $$=(q,root=document)=>Array.from(root.querySelectorAll(q));
     const escapeHtml=(x)=>String(x??'').replace(/[<>&]/g,'');
     const formatMoney=(x)=>'KSh '+Number(x).toFixed(2);
     const approvalMediaFields={}, approvalMediaPreview=async()=>{};
     const setFormStatus=(el,message='')=>{el.textContent=message};
     const state={activeApproval:null,approvals:[
       {kind:'wallet_withdrawal',record_id:'wd',title:'Wallet Withdrawal',status:'pending_call',payload:{requested_amount_kes:200,withdrawal_fee_kes:13}},
       {kind:'service_provider_application',record_id:'sp',title:'Service Provider',status:'pending',payload:{}}
     ]};
     window.fixture={writes:0,withdrawal:state.approvals[0]};
     const db={rpc:async()=>{window.fixture.writes++;throw new Error('Unexpected financial action')}};
     const withButtonLock=async(button,label,fn)=>fn();
     const closeModals=()=>{$$('.modal').forEach(el=>el.hidden=true);state.activeApproval=null};
     `+source.slice(fnStart,fnEnd)+`
     $('#openWithdrawal').addEventListener('click',()=>openApproval('wallet_withdrawal','wd'));
     $('#openProvider').addEventListener('click',()=>openApproval('service_provider_application','sp'));
     $$('[data-close-modal]').forEach(button=>button.addEventListener('click',closeModals));
     $$('#reviewActions [data-review-action]').forEach(button=>button.addEventListener('click',()=>reviewApproval(button)));
   `});
   const modal=page.locator('#approvalReviewModal'), action=page.locator('#reviewActions .primary');
   const open=async()=>{await page.locator('#openWithdrawal').click();await modal.waitFor({state:'visible',timeout:3000});};
   const close=async()=>modal.locator('header [data-close-modal]').click();
   await open();
   assert.equal(await action.getAttribute('data-review-action'),'contacted');
   assert.match(await action.textContent(),/Record Verified Customer Call/);
   assert.match(await modal.locator('#reviewDetails').textContent(),/KSh 213/);
   await action.click(); // Missing independent evidence must still fail before any RPC.
   assert.match(await modal.locator('#reviewStatus').textContent(),/Complete independent identity/);
   await modal.locator('#walletCallbackReference').fill('fixture-case');
   await close();
   await open(); // Original crash: primary button no longer has data-review-action="approve".
   assert.equal(await action.getAttribute('data-review-action'),'contacted');
   assert.equal(await modal.locator('#walletCallbackReference').inputValue(),'');
   await close();
   await page.locator('#openProvider').click();await modal.waitFor({state:'visible'});
   assert.equal(await action.getAttribute('data-review-action'),'approve');
   assert.equal(await modal.locator('#reviewWalletCallbackProof').isVisible(),false);
   assert.equal(await modal.locator('[data-review-action="changes_requested"]').isVisible(),true);
   await close();await open();await close();
   await page.evaluate(()=>{const w=window.fixture.withdrawal;w.status='pending_call';w.payload.contacted_at='2026-12-25T05:00:00Z';w.payload.admin_notes='Customer identity, callback and payout ownership independently verified.'});
   await open();
   assert.equal(await action.getAttribute('data-review-action'),'approve');assert.equal(await action.isVisible(),true);
   assert.equal(await modal.locator('#reviewWalletCallbackProof').isVisible(),false);
   await close();
   await page.evaluate(()=>window.fixture.withdrawal.status='approved_processing');
   await open();
   assert.equal(await action.isVisible(),false);assert.equal(await modal.locator('[data-review-action="reject"]').isVisible(),false);
   assert.match(await modal.locator('#reviewStatus').textContent(),/Awaiting Payout Proof/);
   assert.equal(await page.evaluate(()=>window.fixture.writes),0);
   assert.deepEqual(errors,[]);
   await page.close();
  }
  console.log('Admin approval review browser regression passed: reopen, cross-type, callback checkpoint, approved payout state; no financial RPCs.');
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
