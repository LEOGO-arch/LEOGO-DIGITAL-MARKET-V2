const test=require('node:test');
const assert=require('node:assert/strict');
const vm=require('node:vm');
const fs=require('node:fs');
const source=fs.readFileSync('js/loans.js','utf8');
const gate=source.slice(source.indexOf('function loanAvailability()'),source.indexOf('function ensureUI()'));
function fixture(){
 const nodes={walletLoanConsent:{checked:true},walletLoanAgreementRead:{checked:true},walletLoanAgreementName:{value:'Synthetic Tester'},walletAssetTerms:{checked:true}};
 const button={};nodes.walletLoanPreviewForm={querySelector:()=>button};
 const field=()=>({hidden:false,control:{disabled:false},querySelectorAll(){return [this.control]}});
 nodes.walletLoanIdentitySection=field();nodes.walletLoanAssetSection=field();
 nodes.walletLoanAvailability={classList:{toggle(){}}};
 const context={user:{id:'test'},overviewReady:true,agreementReady:true,currentAgreement:()=>({master:{id:'master'},product:{id:'product'}}),type:'savings_history',submitting:false,overview:{eligibility:{applications_enabled:true,wallet_active:true,eligible:true,max_eligible_amount_kes:1000},settings:{saving_applications_enabled:true,asset_applications_enabled:true,asset_max_loan_amount_kes:50000}},reason:()=> 'Not eligible', $:sel=>nodes[sel.slice(1)],currentLoanType:()=>context.type};
 // Mock closest labels, which are separate from actual inputs.
 for(const id of ['walletLoanConsent','walletLoanAgreementRead','walletLoanAgreementName'])nodes[id].closest=()=>null;
 vm.createContext(context);vm.runInContext(gate,context);
 return {context,nodes,button};
}
test('closed switch hides uploads and disables application with preview notice',()=>{
 const {context:c,nodes:n,button:b}=fixture();
 c.overview.settings.saving_applications_enabled=false;
 assert.equal(c.canApply(),false);c.toggleApplicationFields(false);c.updateApplyButton();
 assert.match(n.walletLoanAvailability.textContent,/Service currently not available/);assert.equal(n.walletLoanIdentitySection.hidden,true);assert.equal(n.walletLoanIdentitySection.control.disabled,true);assert.equal(b.disabled,true);
});
test('each loan switch operates independently and obeys all acknowledgements',()=>{
 const {context:c,nodes:n,button:b}=fixture();
 c.overview.settings.saving_applications_enabled=false;c.type='asset_secured';assert.equal(c.canApply(),true);
 n.walletAssetTerms.checked=false;c.updateApplyButton();assert.equal(b.disabled,true);
 n.walletAssetTerms.checked=true;n.walletLoanAgreementRead.checked=false;assert.equal(c.canApply(),false);
 n.walletLoanAgreementRead.checked=true;n.walletLoanConsent.checked=false;assert.equal(c.canApply(),false);
 n.walletLoanConsent.checked=true;n.walletLoanAgreementName.value='';assert.equal(c.canApply(),false);
 n.walletLoanAgreementName.value='QA';c.updateApplyButton();assert.equal(b.disabled,false);assert.match(b.textContent,/Apply for Asset Loan/);
 c.overview.settings.asset_applications_enabled=false;assert.equal(c.canApply(),false);
 c.overview.settings.saving_applications_enabled=true;c.type='savings_history';assert.equal(c.canApply(),true);
});
test('unverified service, wallet or eligibility cannot allow applying',()=>{
 const {context:c}=fixture();c.overviewReady=false;assert.equal(c.canApply(),false);c.overviewReady=true;
 c.overview.eligibility.wallet_active=false;assert.equal(c.canApply(),false);c.overview.eligibility.wallet_active=true;
 c.overview.eligibility.eligible=false;assert.equal(c.canApply(),false);c.type='asset_secured';assert.equal(c.canApply(),true);
 c.overview.eligibility.has_open_application=true;assert.equal(c.canApply(),false);c.overview.eligibility.has_open_application=false;
 c.overview.eligibility.has_active_loan=true;assert.equal(c.canApply(),false);c.overview.eligibility.has_active_loan=false;c.user=null;assert.equal(c.canApply(),false);
});
test('apply path rechecks settings before uploading and sends versioned acknowledgement',()=>{
 assert.match(source,/if\(!await load\(user\)/);
 assert.match(source,/application_agreement_version:APPLICATION_AGREEMENT_VERSION/);
 assert.match(source,/acceptedFingerprint!==agreementFingerprint/);
 assert.match(source,/setInterval\(\(\)=>\{if\(loanPanelVisible\(\)&&!submitting\)load\(\);\},30000\)/);
});
