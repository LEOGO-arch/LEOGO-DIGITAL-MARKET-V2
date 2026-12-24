const assert=require('node:assert/strict');
const {test}=require('node:test');
const fs=require('node:fs'),vm=require('node:vm');
const original=fs.readFileSync('admin/loans.js','utf8');
const marker="if(document.readyState==='loading')";
const source=original.slice(0,original.indexOf(marker))+
 ';globalThis.loanTest={loadAll,saveSettings,resetSettingsOwner,numberFields,booleanFields,markDirty:()=>{settingsDirty=true;}};})();';
function harness(){
 let access={active:true,userId:'admin-a',epoch:1},responses=[],calls=[],refreshes=0,refreshIdentity='admin-a';
 const status={textContent:''},button={disabled:true},elements={};
 const form={elements,reportValidity:()=>true,querySelector:()=>button,reset(){for(const el of Object.values(elements)){el.value='';el.checked=false;}}};
 const client={
  rpc(name,args){calls.push({name,args});return {abortSignal(){const next=responses.shift();assert.ok(next,'Unexpected RPC '+name);assert.equal(name,next.name);return typeof next.result==='function'?next.result():Promise.resolve(next.result);}};},
  auth:{async refreshSession(){refreshes++;return {data:{session:{access_token:'mock',user:{id:refreshIdentity}}}};}}
 };
 const document={querySelector:s=>s==='#adminLoanSettings'?form:s==='#adminLoanSettingsStatus'?status:null,dispatchEvent(){}};
 const c=vm.createContext({window:{leogoAdminDb:client,leogoAdminAccess:()=>access},document,AbortController,setTimeout,clearTimeout,CustomEvent:class{},console});
 vm.runInContext(source,c);
 const api=c.loanTest;
 const baseline={};
 for(const k of api.numberFields){elements[k]={type:'number',value:'',disabled:true};baseline[k]=1;}
 for(const k of api.booleanFields){elements[k]={type:'checkbox',checked:false,disabled:true};baseline[k]=false;}
 function queue(name,result){responses.push({name,result});}
 function loadQueue(data=baseline){
  queue('admin_get_wallet_loan_settings',{data});
  queue('admin_wallet_loan_summary',{data:{}});
  queue('admin_list_wallet_loan_applications_v2',{error:{message:'Offline'},status:0});
  queue('admin_list_wallet_loans',{data:[]});
  queue('admin_list_wallet_loan_repayments',{data:[]});
 }
 async function load(){loadQueue();await api.loadAll();}
 function change(){elements.asset_max_loan_amount_kes.value='50000';elements.asset_applications_enabled.checked=true;api.markDirty();return {...baseline,asset_max_loan_amount_kes:50000,asset_applications_enabled:true};}
 function save(){return api.saveSettings({preventDefault(){},currentTarget:form});}
 return {api,form,button,elements,baseline,status,calls,queue,loadQueue,load,change,save,get refreshes(){return refreshes;},setRefreshIdentity:id=>refreshIdentity=id,switchAdmin(){access={active:true,userId:'admin-b',epoch:2};api.resetSettingsOwner(access);}};
}
test('authoritative settings load even if portfolio requests fail; background refresh does not overwrite dirty fields',async()=>{
 const h=harness();await h.load();assert.equal(h.button.disabled,false);assert.equal(h.elements.asset_max_loan_amount_kes.value,1);
 h.change();h.loadQueue();await h.api.loadAll();assert.equal(h.elements.asset_max_loan_amount_kes.value,'50000');assert.equal(h.elements.asset_applications_enabled.checked,true);
});
test('save remains disabled until existing settings are loaded',async()=>{
 const h=harness();await h.save();assert.equal(h.calls.length,0);assert.match(h.status.textContent,/must load/);
});
test('confirmed save uses one audited RPC and accepts exact server response',async()=>{
 const h=harness();await h.load();const payload=h.change();h.queue('admin_save_wallet_loan_settings',{data:payload,status:200});await h.save();
 assert.match(h.status.textContent,/saved and audited/);assert.equal(h.button.disabled,false);assert.equal(h.elements.asset_max_loan_amount_kes.value,50000);
});
test('network failure is read back, never automatically replayed',async()=>{
 const h=harness();await h.load();const payload=h.change();h.queue('admin_save_wallet_loan_settings',{status:0,error:{message:'TypeError: Failed to fetch'}});h.queue('admin_get_wallet_loan_settings',{data:payload});await h.save();
 assert.match(h.status.textContent,/match your entries/);assert.equal(h.calls.filter(x=>x.name==='admin_save_wallet_loan_settings').length,1);assert.equal(h.refreshes,0);
});
test('unconfirmed network failure retains entered values, does not falsely claim success',async()=>{
 const h=harness();await h.load();h.change();h.queue('admin_save_wallet_loan_settings',()=>Promise.reject(new TypeError('Failed to fetch')));h.queue('admin_get_wallet_loan_settings',{data:h.baseline});await h.save();
 assert.match(h.status.textContent,/could not be confirmed/);assert.equal(h.elements.asset_max_loan_amount_kes.value,'50000');assert.equal(h.button.disabled,false);assert.equal(h.calls.filter(x=>x.name==='admin_save_wallet_loan_settings').length,1);
});
test('definitive expired JWT rejection refreshes once for same admin and retries',async()=>{
 const h=harness();await h.load();const payload=h.change();h.queue('admin_save_wallet_loan_settings',{status:401,error:{code:'PGRST301',message:'JWT expired'}});h.queue('admin_save_wallet_loan_settings',{data:payload,status:200});await h.save();
 assert.equal(h.refreshes,1);assert.match(h.status.textContent,/saved and audited/);assert.equal(h.calls.filter(x=>x.name==='admin_save_wallet_loan_settings').length,2);
});
test('permission denial is never retried; changed identity cannot retry',async()=>{
 const h=harness();await h.load();h.change();h.queue('admin_save_wallet_loan_settings',{status:403,error:{message:'Fee settings permission required'}});await h.save();
 assert.equal(h.refreshes,0);assert.match(h.status.textContent,/permission required/);
 h.setRefreshIdentity('admin-b');h.queue('admin_save_wallet_loan_settings',{status:401,error:{message:'JWT expired'}});await h.save();assert.match(h.status.textContent,/session expired/);assert.equal(h.calls.filter(x=>x.name==='admin_save_wallet_loan_settings').length,2);
});
test('double submit is blocked and late response cannot change next admin form',async()=>{
 const h=harness();await h.load();const payload=h.change();let resolve;const pending=new Promise(r=>resolve=r);
 h.queue('admin_save_wallet_loan_settings',()=>pending);const first=h.save();assert.equal(h.button.disabled,true);await h.save();assert.equal(h.calls.filter(x=>x.name==='admin_save_wallet_loan_settings').length,1);
 h.switchAdmin();resolve({data:payload,status:200});await first;assert.equal(h.button.disabled,true);assert.equal(h.elements.asset_max_loan_amount_kes.value,'');
});
