'use strict';
const assert=require('node:assert/strict');
(async()=>{
 const {isWalletStatusJob,canDispatchWalletStatus,claimWalletStatus,explicitWalletSmsAcceptance}=await import('../supabase/functions/send-order-sms/wallet-status-policy.mjs');
 const job={id:'j',event_key:'wallet_withdrawal_status:x:completed',status:'pending',attempt_count:0,sent_at:null,next_attempt_at:null};
 assert.equal(isWalletStatusJob(job),true);assert.equal(isWalletStatusJob({event_key:'pickup_ready'}),false);
 assert.equal(canDispatchWalletStatus(job),true);
 for(const change of [{status:'sending'},{status:'sent'},{sent_at:'2026-12-24T00:00:00Z'},{attempt_count:5},{next_attempt_at:'infinity'},{next_attempt_at:'invalid'},{next_attempt_at:'2999-01-01T00:00:00Z'}])assert.equal(canDispatchWalletStatus({...job,...change}),false);
 assert.equal(canDispatchWalletStatus({...job,status:'failed',next_attempt_at:'2026-01-01T00:00:00Z'},Date.parse('2026-12-24')),true);
 const seen=[];const update={eq(...a){seen.push(['eq',...a]);return this},is(...a){seen.push(['is',...a]);return this},select(...a){seen.push(['select',...a]);return this},maybeSingle(){return Promise.resolve({data:null,error:null})}};
 assert.equal((await claimWalletStatus(update,job)).data,null);assert.deepEqual(seen,[['eq','status','pending'],['eq','attempt_count',0],['is','sent_at',null],['select','id']]);
 assert.equal(explicitWalletSmsAcceptance(true,200),true);for(const code of [null,0,400,undefined])assert.equal(explicitWalletSmsAcceptance(true,code),false);assert.equal(explicitWalletSmsAcceptance(false,200),false);
 console.log('Wallet status SMS contract passed: isolated routes, concurrent claim and bounded retry, explicit acceptance.');
})().catch(e=>{console.error(e);process.exitCode=1;});
