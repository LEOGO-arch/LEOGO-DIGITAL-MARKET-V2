const test=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const vm=require('node:vm');const source=fs.readFileSync('js/wallet-loan-simulation.js','utf8');
test('disbursed test loan displays receipt and distinguishes settled loan',()=>{
 const block=source.slice(source.indexOf('    if (record.started_at) {'),source.indexOf('      if (!admin && !live && record.remaining_kes > 0)'));
 function render(remaining,live=false){
  const nodes=[];const make=(tag,text)=>({tag,text,children:[],append(...items){this.children.push(...items)}});
  const card={append(...items){nodes.push(...items)}};
  const record={started_at:'2026-12-24T08:00:00Z',due_date:'2027-01-23',remaining_kes:remaining,snapshot:{simulation_only:!live,loan_type:'savings_history',principal_kes:100,simulated_net_disbursement_kes:100,total_due_kes:103}};
  vm.runInNewContext(block+'}',{record,card,make,live,money:n=>'KSh '+n,when:x=>x});
  return JSON.stringify(nodes);
 }
 assert.match(render(93),/Test loan disbursed/);assert.match(render(93),/KSh 100 \(not spendable\)/);assert.match(render(93),/Test repayments recorded: KSh 10/);
 assert.match(render(0),/Test loan fully repaid/);
 assert.match(render(93,true),/Loan disbursed/);assert.match(render(93,true),/Wallet credit: KSh 100/);assert.doesNotMatch(render(93,true),/not spendable|Test loan/);
});
test('test-only action uses existing idempotent simulator RPC and staging fixture stays allowlisted',()=>{
 assert.match(source,/Disburse test loan/);assert.match(source,/admin_start_wallet_loan_simulation/);assert.match(source,/if \(staging && !admin\)/);assert.match(source,/authorized === true/);assert.match(source,/create_staging_savings_loan_qa_application/);
});
