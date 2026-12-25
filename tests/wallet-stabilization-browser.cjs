'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..'),read=p=>fs.readFileSync(path.join(root,p),'utf8');
const html=read('index.html');
const start=html.indexOf('<section class="customer-view" data-customer-panel="wallet">');
const end=html.indexOf('<section class="customer-view" data-customer-panel="lipapolepole">',start);
assert.ok(start>=0&&end>start);

(async()=>{
const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
try{
 const page=await browser.newPage({viewport:{width:390,height:844},acceptDownloads:true});
 const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://wallet-fixture.test/**',route=>route.fulfill({contentType:'text/html',body:'<!doctype html><html><body>'+html.slice(start,end)+'</body></html>'}));
 await page.goto('https://wallet-fixture.test/');
 await page.evaluate(()=>{
  const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Nairobi',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const dt=new Date(today+'T12:00:00+03:00');dt.setUTCDate(dt.getUTCDate()-1);const yesterday=dt.toISOString().slice(0,10);
  window.fixture={user:{id:'customer-a',email:'fixture@example.invalid'},year:today,charges:[],fee:10,failSnapshot:true,chargeCalls:0,smsCalls:[],confirmCalls:[]};
  const rows=[{id:'l1',created_at:yesterday+'T10:00:00Z',entry_type:'normal_saving',direction:'credit',amount_kes:500,description:'Savings'},{id:'l2',created_at:today+'T01:00:00Z',entry_type:'challenge_saving',direction:'credit',amount_kes:50,description:'Challenge'},{id:'l3',created_at:today+'T02:00:00Z',entry_type:'shopping_reward',direction:'credit',amount_kes:22,description:'Fixture voucher',credit_source:'vacant_house_submission'}];
  const tables={
   wallet_accounts:{user_id:'customer-a',account_status:'active'},wallet_deposit_requests:[],wallet_ledger_entries:rows,
   wallet_loan_applications:[],wallet_withdrawal_requests:[],wallet_settings:{maintenance_fee_kes:100,statement_fee_per_200_kes:10},wallet_shopping_rewards:[]
  };
  const client={
   auth:{getSession:async()=>({data:{session:{user:window.fixture.user}}})},
   functions:{invoke:async(name,{body})=>{
     const f=window.fixture;f.smsCalls.push({name,body});
     if(f.smsCalls.length===1)return {data:{success:false,code:'otp_delivery_unavailable'}};
     return {data:{success:true,code:'otp_sent',challenge_id:'fixture-challenge',phone_last4:'0001'}};
    }},
   from(table){const history=table==='wallet_statement_downloads'&&window.fixture.chargeCalls>=2?[{id:'snapshot-a',statement_format:'excel',statement_from:null,statement_to:null,requested_at:today+'T02:00:00Z',fee_amount_kes:20}]:null;const res={data:history??tables[table]??[],error:null};return {select(){return this},eq(){return this},order(){return this},limit(){return this},in(){return this},maybeSingle(){return Promise.resolve(res)},single(){return Promise.resolve(res)},then(resolve){return Promise.resolve(res).then(resolve)}}},
   rpc:async(name,args)=>{
    const f=window.fixture;
    switch(name){
     case 'get_my_wallet_challenge_progress': {
      const oldStart=new Date(yesterday+'T12:00:00+03:00');oldStart.setUTCDate(oldStart.getUTCDate()-6);
      const expired={id:'expired-challenge',start_date:oldStart.toISOString().slice(0,10),end_date:yesterday,period_days:7,daily_amount_kes:50,challenge_status:'active',covered:1,pending:0,days:[{challenge_date:yesterday,request_status:'confirmed'}]};
      const active={id:'challenge',start_date:yesterday,end_date:today,period_days:7,daily_amount_kes:50,challenge_status:'active',covered:1,pending:1,days:[{challenge_date:yesterday,request_status:'confirmed'},{challenge_date:today,request_status:'pending'}]};
      return {data:{success:true,streak:1,challenges:f.expiredOnly?[expired]:[expired,active]}};
     }
     case 'get_wallet_security_status':return {data:{success:true,pin_is_set:true,pin_locked_until:null}};
     case 'get_wallet_withdrawal_fee_quote':return {data:{success:true,amount:args.p_amount,fee:13,total:args.p_amount+13}};
     case 'confirm_wallet_withdrawal_otp':
      f.confirmCalls.push(args);
      if(args.p_code!=='567890')return {data:{success:false,code:'invalid_otp'}};
      return {data:{success:true,code:'submitted',request_id:'fixture-withdrawal'}};
     case 'submit_wallet_withdrawal':throw new Error('Legacy withdrawal bypass called');
     case 'get_my_wallet_summary':return {data:{success:true,balance:550,cash_balance:550,withdrawable:150,reserved:400,total_saved:550,points:22}};
     case 'get_wallet_statement_quote_v3':{const count=args.p_statement_kind==='voucher'?1:args.p_statement_kind==='cash'?2:3;return {data:{success:true,statement_kind:args.p_statement_kind,transaction_count:count,visible_transaction_count:count,fee_amount_kes:f.fee}};}
     case 'charge_wallet_statement_download_v3':
      f.charges.push(args);f.chargeCalls++;
      if(f.chargeCalls===1){f.fee=20;return {data:{success:false,code:'statement_quote_changed'}};}
      return {data:{success:true,code:f.chargeCalls>2?'already_charged':'charged',download_id:'snapshot-a',fee_amount_kes:20}};
     case 'get_wallet_statement_snapshot_page':
      if(f.failSnapshot){f.failSnapshot=false;return {error:{message:'Network interrupted'}};}
      return {data:{success:true,records:rows}};
     default:return {data:{success:true}};
    }
   }
  };
  window.leogoAuth={client};window.leogoPayments={getDestination:async()=>({data:null,error:null}),paymentNumber:()=>'',typeLabel:()=>'',destinationName:()=>'',renderInstructions:()=>{}};
 });
 await page.addScriptTag({path:path.join(root,'js/wallet.js')});
 await page.waitForFunction(()=>document.querySelector('#walletConnectionBadge').textContent==='LIVE & SECURE'&&document.querySelector('#walletStatementFee').textContent==='KSh 10');
 assert.match(await page.locator('#walletAvailableBalance').textContent(),/550/);
 assert.match(await page.locator('#walletWithdrawableBalance').textContent(),/150/);
 await page.locator('[data-wallet-tab="challenge"]').click();
 assert.equal(await page.locator('#walletChallengeCalendar .is-covered').count(),1);
 assert.equal(await page.locator('#walletChallengeCalendar .is-pending').count(),1);
 assert.match(await page.locator('#walletChallengeHistory').textContent(),/1\/7 covered/);
 assert.match(await page.locator('#walletChallengeSummary').textContent(),/not a debt/);
 const history=page.locator('#walletChallengeHistory p');
 assert.match(await history.nth(0).textContent(),/Ended/);
 assert.match(await history.nth(1).textContent(),/Active/);
 assert.doesNotMatch(await page.locator('#walletChallengeSummary').textContent(),/period ended/i);
 // An expired stored active row is never labelled active and optional catch-up is preserved.
 await page.evaluate(()=>{window.fixture.expiredOnly=true;window.dispatchEvent(new Event('leogo:walletrefresh'));});
 await page.waitForFunction(()=>document.querySelector('#walletChallengeSummary').textContent.includes('Challenge period ended.'));
 assert.match(await history.nth(0).textContent(),/Ended/);
 assert.equal(await page.locator('#walletChallengeCalendar .can-pay').count(),6);
 assert.equal(await page.locator('#walletChallengePaymentForm').isVisible(),true);
 await page.evaluate(()=>{window.fixture.expiredOnly=false;window.dispatchEvent(new Event('leogo:walletrefresh'));});
 await page.waitForFunction(()=>document.querySelector('#walletConnectionBadge').textContent==='LIVE & SECURE'&&!document.querySelector('#walletChallengeSummary').textContent.includes('Challenge period ended.'));
 await page.locator('[data-wallet-tab="statements"]').click();
 await page.locator('#walletStatementConsent').check();
 await page.locator('#walletDownloadExcel').click();
 await page.waitForFunction(()=>document.querySelector('#walletStatementStatus').textContent.includes('price or transaction count changed'));
 assert.equal(await page.locator('#walletStatementConsent').isChecked(),false);
 assert.equal(await page.locator('#walletDownloadExcel').isEnabled(),false);
 assert.match(await page.locator('#walletStatementFee').textContent(),/20/);
 await page.locator('#walletStatementConsent').check();
 await page.locator('#walletDownloadExcel').click();
 await page.waitForFunction(()=>document.querySelector('#walletStatementStatus').textContent.includes('Retry the same statement type, format and dates'));
 assert.equal(await page.locator('#walletDownloadExcel').isEnabled(),true);
 const downloadPromise=page.waitForEvent('download');
 await page.locator('#walletDownloadExcel').click();
 const download=await downloadPromise;
 assert.match(download.suggestedFilename(),/LEOGO-general-Statement.*\.xls/);
 await page.waitForFunction(()=>document.querySelector('#walletStatementStatus').textContent.includes('no new deduction'));
 const calls=await page.evaluate(()=>window.fixture.charges);
 assert.equal(calls.length,3);
 assert.equal(calls[0].p_expected_fee,10);assert.equal(calls[1].p_expected_fee,20);
 assert.equal(calls[1].p_client_request_id,calls[2].p_client_request_id);
 assert.equal(calls[2].p_expected_user_id,'customer-a');
 const recovery=page.waitForEvent('download');
 await page.getByRole('button',{name:'Recover without new fee'}).click();
 await recovery;
 await page.waitForFunction(()=>document.querySelector('#walletStatementStatus').textContent.includes('Previous statement recovered'));
 assert.equal(await page.evaluate(()=>window.fixture.charges.length),3);
 await page.locator('#walletStatementKind').selectOption('voucher');
 await page.waitForFunction(()=>document.querySelector('#walletStatementTransactionCount').textContent.includes('1 transaction')&&!document.querySelector('#walletStatementConsent').disabled);
 assert.equal(await page.locator('#walletStatementConsent').isChecked(),false);
 assert.doesNotMatch(await page.locator('#walletStatementPreview').textContent(),/Challenge|Verified savings cash movement/);
 await page.locator('#walletStatementConsent').check();
 const voucherEvent=page.waitForEvent('download');await page.locator('#walletDownloadExcel').click();
 const voucherFile=await voucherEvent;assert.match(voucherFile.suggestedFilename(),/LEOGO-voucher-Statement/);
 const voucherText=fs.readFileSync(await voucherFile.path(),'utf8');
 assert.match(voucherText,/SHOPPING VOUCHER &amp; LOYALTY STATEMENT/);assert.doesNotMatch(voucherText,/Cash credit \(KSh\)|Challenge/);
 await page.waitForFunction(()=>document.querySelector('#walletStatementStatus').textContent.includes('statement downloaded'));
 assert.equal(await page.evaluate(()=>window.fixture.charges.at(-1).p_statement_kind),'voucher');
 await page.locator('#walletStatementKind').selectOption('cash');
 await page.waitForFunction(()=>document.querySelector('#walletStatementTransactionCount').textContent.includes('2 transactions')&&!document.querySelector('#walletStatementConsent').disabled);
 assert.doesNotMatch(await page.locator('#walletStatementPreview').textContent(),/Fixture voucher|Non-withdrawable loyalty/);
 await page.locator('#walletStatementConsent').check();
 const cashEvent=page.waitForEvent('download');await page.locator('#walletDownloadPdf').click();
 const cashFile=await cashEvent;assert.match(cashFile.suggestedFilename(),/LEOGO-cash-Statement/);
 const cashText=fs.readFileSync(await cashFile.path(),'utf8');
 assert.match(cashText,/SAVINGS & WITHDRAWAL STATEMENT/);assert.doesNotMatch(cashText,/Fixture voucher|POINTS BAL/);
 await page.waitForFunction(()=>document.querySelector('#walletStatementStatus').textContent.includes('statement downloaded'));
 assert.equal(await page.evaluate(()=>window.fixture.charges.at(-1).p_statement_kind),'cash');
 await page.locator('[data-wallet-tab="withdraw"]').click();
 await page.locator('#walletWithdrawalToggle').click();
 await page.locator('#walletWithdrawalAmount').fill('100');
 await page.waitForFunction(()=>document.querySelector('#walletWithdrawalFeeQuote').textContent.includes('KSh 113'));
 await page.locator('#walletSettlementMethod').selectOption('mpesa');
 await page.locator('#walletSettlementName').fill('QA Customer');
 await page.locator('#walletSettlementNumber').fill('0700000001');
 await page.locator('#walletWithdrawalConsent').check();
 await page.locator('#walletWithdrawalPin').fill('4826');
 await page.locator('#walletWithdrawalForm button[type=submit]').click();
 await page.waitForFunction(()=>document.querySelector('#walletWithdrawalStatus').textContent.includes('could not be sent safely'));
 assert.equal(await page.locator('#walletWithdrawalOtpForm').isVisible(),false);
 assert.equal(await page.locator('#walletWithdrawalPin').inputValue(),'');
 await page.locator('#walletWithdrawalPin').fill('4826');
 await page.locator('#walletWithdrawalForm button[type=submit]').click();
 await page.locator('#walletWithdrawalOtpForm').waitFor({state:'visible'});
 assert.equal(await page.locator('#walletWithdrawalForm').isVisible(),false);
 assert.match(await page.locator('#walletWithdrawalOtpSummary').textContent(),/KSh 100.*0001/);
 assert.equal(await page.evaluate(()=>window.fixture.confirmCalls.length),0);
 await page.locator('#walletWithdrawalOtpCode').fill('123123');
 await page.locator('#walletWithdrawalOtpForm button[type=submit]').click();
 await page.waitForFunction(()=>document.querySelector('#walletWithdrawalOtpStatus').textContent.includes('incorrect'));
 await page.locator('#walletWithdrawalOtpCode').fill('567890');
 await page.locator('#walletWithdrawalOtpForm button[type=submit]').click();
 await page.waitForFunction(()=>document.querySelector('#walletWithdrawalStatus').textContent.includes('Withdrawal authorized and requested'));
 assert.equal(await page.locator('#walletWithdrawalOtpForm').isVisible(),false);
 const smsCalls=await page.evaluate(()=>window.fixture.smsCalls);
 assert.equal(smsCalls.length,2);assert.equal(smsCalls[1].name,'wallet-withdrawal-otp');assert.equal(smsCalls[1].body.amount,100);assert.equal(smsCalls[1].body.expected_fee,13);assert.equal(smsCalls[0].body.request_id,smsCalls[1].body.request_id);
 const confirmCalls=await page.evaluate(()=>window.fixture.confirmCalls);
 assert.equal(confirmCalls.length,2);assert.deepEqual(Object.keys(confirmCalls[1]).sort(),['p_challenge','p_code']);
 await page.locator('#walletPinToggle').click();await page.locator('#walletCurrentPin').fill('4826');
 await page.evaluate(()=>document.dispatchEvent(new CustomEvent('leogo:authchange',{detail:{user:null}})));
 assert.equal(await page.locator('#walletCurrentPin').inputValue(),'');
 assert.equal(await page.locator('#walletPinForm').isVisible(),false);
 assert.match(await page.locator('#walletConnectionBadge').textContent(),/SIGN IN REQUIRED/);
 assert.deepEqual(errors,[]);await page.close();

 const admin=await browser.newPage({viewport:{width:900,height:800}});
 await admin.setContent('<!doctype html><html><body></body></html>');
 await admin.evaluate(()=>{window.proofArgs=null;window.leogoAdminDb={rpc:async(name,args)=>{window.proofArgs=args;return {data:true};}};});
 await admin.addScriptTag({path:path.join(root,'admin/payment-verification-proof.js')});
 await admin.evaluate(()=>{window.leogoAdminDb.rpc('admin_review_approval',{p_kind:'wallet_deposit',p_decision:'approve',p_notes:'Fixture only'});});
 assert.equal(await admin.locator('input[name=reference]').getAttribute('required'),'');
 await admin.locator('input[name=reference]').fill('QA12345678');
 await admin.locator('input[name=receivedAmount]').fill('500');
 await admin.locator('input[name=recipientVerified]').check();
 await admin.getByRole('button',{name:'Record & continue'}).click();
 await admin.waitForFunction(()=>window.proofArgs?.p_notes.includes('Verified received amount (KSh): 500.00'));
 assert.match(await admin.evaluate(()=>window.proofArgs.p_notes),/Payment recipient verified: yes/);
 await admin.evaluate(()=>{window.proofArgs=null;window.leogoAdminDb.rpc('admin_review_approval',{p_kind:'premium_payment',p_decision:'approve',p_notes:''});});
 assert.equal(await admin.locator('input[name=receivedAmount]').count(),0);
 await admin.locator('input[name=reference]').fill('QA87654321');
 await admin.getByRole('button',{name:'Record & continue'}).click();
 await admin.waitForFunction(()=>window.proofArgs?.p_notes.includes('QA87654321'));
 await admin.close();
 const custody=await browser.newPage({viewport:{width:900,height:800}});
 await custody.setContent('<!doctype html><html><body><section data-admin-panel="wallet"></section></body></html>');
 await custody.evaluate(()=>{
   window.calls=[];window.partner={enabled:true,custody_partner_approved:true,partner_agreement_reference:'  ',partner_name:'Test Partner',atomic_ledger_verified:true,refund_flow_verified:true,settlement_reconciliation_verified:true};
   window.leogoAdminDb={rpc:async(name)=>{window.calls.push(name);return {data:name==='admin_get_wallet_partner_settlement'?window.partner:name==='admin_list_wallet_order_settlement_reconciliation'?[]:{}}}};
   window.leogoProtectedAdmin={capture:()=>({}),current:()=>true,watch:(permissions,run,reset)=>{if(permissions.length===1)window.adminReset=reset;void run();}};
 });
 await custody.addScriptTag({path:path.join(root,'admin/wallet-partner-settlement.js')});
 await custody.locator('#walletCustodyAgreementWarning').waitFor({state:'visible'});
 assert.match(await custody.locator('#walletCustodyAgreementWarning').textContent(),/agreement reference is missing.*checkout remains enabled/i);
 assert.equal(await custody.locator('#walletCheckoutActivationState').textContent(),'Active');
 assert.match(await custody.locator('#walletCheckoutReadiness').textContent(),/Custody agreement reference recorded pending/);
 assert.equal(await custody.locator('#walletCheckoutActivate').isEnabled(),false);
 assert.equal(await custody.locator('#walletCheckoutDeactivate').isEnabled(),true);
 await custody.evaluate(()=>{window.partner.partner_agreement_reference='QA-REF';});
 await custody.locator('#walletPartnerRefresh').click();
 await custody.locator('#walletCustodyAgreementWarning').waitFor({state:'hidden'});
 assert.match(await custody.locator('#walletCheckoutReadiness').textContent(),/Custody agreement reference recorded ✓/);
 assert.equal(await custody.locator('#walletCheckoutActivationState').textContent(),'Active');
 assert.equal(await custody.evaluate(()=>window.calls.some(x=>x.includes('save')||x.includes('set_wallet_checkout'))),false);
 await custody.evaluate(()=>window.adminReset());
 assert.equal(await custody.locator('#walletCustodyAgreementWarning').textContent(),'');
 await custody.close();
 console.log('Wallet browser regression passed: challenge history, distinct cash/reservations, quote change, same-request statement recovery, SMS failure and code authorization, sign-out PIN cleanup, wallet-specific Admin evidence.');
}finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
