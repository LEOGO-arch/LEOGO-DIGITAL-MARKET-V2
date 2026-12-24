const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
test('availability is generic and no new payment instructions are rendered without an active loan',()=>{
 const s=fs.readFileSync('js/loans.js','utf8');
 assert.match(s,/Service currently not available\. Please check again later/);
 assert.match(s,/if\(current&&dest\)window\.leogoPayments/);
 assert.match(s,/data\.settings\.saving_applications_enabled=op\.savings_open===true/);
 assert.match(s,/operating_mode==='live'/);
});
test('real and test loan offers invoke separate explicitly identified paths',()=>{
 const s=fs.readFileSync('js/wallet-loan-simulation.js','utf8');
 assert.match(s,/record\.snapshot\.simulation_only===false/);
 assert.match(s,/rpc\('admin_disburse_wallet_loan_live_offer'/);
 assert.match(s,/rpc\('admin_start_wallet_loan_simulation'/);
 assert.match(s,/admin_get_loan_launch_control/);
 assert.match(s,/p_confirmed:mode==='live'/);
 assert.match(s,/panel\.hidden=allRecords\.length===0/);
});
