'use strict';
const assert=require('node:assert/strict');
(async()=>{
 const {sendWithdrawalSms}=await import('../supabase/functions/wallet-withdrawal-otp/sms.mjs');
 const params={apiKey:'test-key',partner:'test-partner',sender:'TEST',phone:'254199000001',otp:'012345',amount:105,accountNumber:'12345678'};
 let calls=0;
 const provider=(status,body)=>async(url,opts)=>{
  calls++;assert.match(url,/^https:\/\/bulksms\.afrinettelecom\.co\.ke\//);
  assert.equal(opts.method,'POST');const payload=JSON.parse(opts.body);
  assert.equal(payload.mobile,params.phone);assert.match(payload.message,/KSh 105.00.*ending 5678.*012345.*5 min/);
  assert.ok(!payload.message.includes('12345678'));
  return {ok:status===200,json:async()=>body};
 };
 assert.equal(await sendWithdrawalSms(params,provider(200,{responses:[{'response-code':200}]})),true);
 assert.equal(await sendWithdrawalSms(params,provider(200,{responses:[{'response-code':400}]})),false);
 assert.equal(await sendWithdrawalSms(params,provider(200,{})),false);
 assert.equal(await sendWithdrawalSms(params,provider(503,{})),false);
 assert.equal(await sendWithdrawalSms(params,async()=>{throw Error('network error');}),false);
 assert.equal(await sendWithdrawalSms({...params,phone:'0700000001'},provider(200,{})),false);
 assert.equal(await sendWithdrawalSms({...params,apiKey:''},provider(200,{})),false);
 assert.equal(calls,4);
 const tagged=await sendWithdrawalSms({...params,fee:13},async(_url,opts)=>{const payload=JSON.parse(opts.body);assert.match(payload.message,/Fee KSh 13.00, total debit KSh 118.00/);return {ok:true,json:async()=>({responses:[{'response-code':200}]})};});assert.equal(tagged,true);
 console.log('Withdrawal SMS provider contract: explicit acceptance, fail closed, masked payout and no implicit retry.');
})().catch(e=>{console.error(e);process.exitCode=1;});
