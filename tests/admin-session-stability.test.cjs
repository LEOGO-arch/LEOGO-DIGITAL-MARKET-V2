const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync('admin/admin.js','utf8');
const category=fs.readFileSync('admin/category-management.js','utf8');
function harness(saved,allowed=true){
 const calls=[],state={user:{id:'admin-a'},admin:{status:'active'}};
 let storage=saved===undefined?null:JSON.stringify(saved);
 const panels=[{dataset:{adminPanel:'dashboard'}},{dataset:{adminPanel:'settings'}},{dataset:{adminPanel:'transport'}}];
 const context={state,sessionStorage:{getItem:()=>storage,setItem:(_,v)=>storage=v,removeItem:()=>storage=null},
   $:q=>q==='.admin-panel.active'?panels[0]:null,
   $$:q=>q==='.admin-panel'?panels:q==='[data-settings-content]'?[{dataset:{settingsContent:'fees'}},{dataset:{settingsContent:'security'}}]:[],
   isSuperAdmin:()=>false,viewAllowed:v=>v==='dashboard'||allowed,
   changeView:(...args)=>calls.push(args),activeTransportSection:'providers',transportSectionMeta:{jobs:{}},
   publishAdminAccess:()=>calls.push('published'),resetAuditLog:()=>{},closeModals:()=>{},showGate:x=>calls.push(x),setFormStatus:()=>{},
   setTimeout:fn=>fn(),stopAdminNotificationRealtime:()=>{},stopSupportChatPolling:()=>{},adminAuthGeneration:0};
 vm.createContext(context);
 vm.runInContext(source.slice(source.indexOf("  const adminRouteKey"),source.indexOf("  const showGate"))+
 source.slice(source.indexOf("  const handleAdminAuthEvent"),source.indexOf("  const initializeAuth"))+
 ';this.restore=restoreAdminRoute;this.event=handleAdminAuthEvent;this.clear=clearAdminRoute;',context);
 return {calls,state,context,getStorage:()=>storage};
}
test('same Admin token refresh and repeated sign-in do not reset screen',()=>{
 const h=harness();
 for(const event of ['TOKEN_REFRESHED','SIGNED_IN','INITIAL_SESSION','USER_UPDATED'])h.context.event(event,{user:{id:'admin-a'}});
 assert.deepEqual(h.calls,[]);assert.equal(h.state.admin.status,'active');
});
test('real sign-out or account change closes protected access',()=>{
 for(const [event,session] of [['SIGNED_OUT',null],['SIGNED_IN',{user:{id:'admin-b'}}]]){
  const h=harness();h.context.event(event,session);assert.equal(h.state.admin,null);assert.ok(h.calls.includes('login'));
 }
});
test('restore only same authorized Admin route, including settings and transport',()=>{
 const a=harness({userId:'admin-a',view:'settings',tab:'fees'});a.context.restore();assert.deepEqual(a.calls,[['settings','fees']]);
 const b=harness({userId:'admin-a',view:'transport',tab:'',transport:'jobs'});b.context.restore();assert.equal(b.context.activeTransportSection,'jobs');
 for(const saved of [{userId:'admin-b',view:'settings',tab:'fees'},{userId:'admin-a',view:'settings',tab:'security'},{userId:'admin-a',view:'nonexistent'}]){
  const h=harness(saved);h.context.restore();assert.deepEqual(h.calls,[]);
 }
 const blocked=harness({userId:'admin-a',view:'settings',tab:'fees'},false);blocked.context.restore();assert.deepEqual(blocked.calls,[]);
});
test('explicit logout removes remembered navigation; category save refreshes locally',()=>{
 const h=harness({userId:'admin-a',view:'settings',tab:'fees'});h.context.clear();assert.equal(h.getStorage(),null);
 assert.match(source,/const signOut = async \(\) => \{\s*clearAdminRoute\(\)/);
 assert.doesNotMatch(category,/location\.reload/);assert.match(category,/leogoRefreshAdminCatalogue/);
 assert.match(source,/window\.addEventListener\('submit', event => \{\s*if \(event\.defaultPrevented\) return;\s*event\.preventDefault\(\)/);
});
