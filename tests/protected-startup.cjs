// Startup regression: no protected requests before verified access; no stale rendering.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const read=path=>fs.readFileSync(path,'utf8');
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const events=()=>{const handlers=new Map();return {addEventListener(n,f){(handlers.get(n)||handlers.set(n,[]).get(n)).push(f)},emit(n){for(const f of handlers.get(n)||[])f()}}};
(async()=>{
  const document=events(),window={};
  let access={active:false,userId:null,epoch:0};
  window.leogoAdminAccess=()=>access;
  vm.runInNewContext(read('admin/protected-startup.js'),{window,document,console});
  const gate=window.leogoProtectedAdmin;
  let wallet=0,advert=0,cleared=0;
  gate.watch(['approvals.read'],async()=>{wallet++},()=>{cleared++});
  gate.watch(['settings.manage'],async()=>{advert++});
  await tick();assert.equal(wallet+advert,0,'No early Admin requests');
  access={active:true,userId:'limited',epoch:1,role:'staff',permissions:['approvals.read']};
  document.emit('leogo:admin-access-change');await tick();
  assert.equal(wallet,1);assert.equal(advert,0,'Unpermitted module did not load');
  document.emit('leogo:admin-access-change');await tick();
  assert.equal(wallet,1,'Same epoch must not reload');
  const old=gate.capture(['approvals.read']);
  access={active:false,userId:null,epoch:2};document.emit('leogo:admin-access-change');await tick();
  assert.equal(gate.current(old,['approvals.read']),false,'Late response from ended session must be discarded');
  assert.ok(cleared>=2);
  access={active:true,userId:'owner',epoch:3,role:'super_admin',permissions:[]};
  document.emit('leogo:admin-access-change');await tick();
  assert.equal(wallet,2);assert.equal(advert,1);
  assert.equal(gate.current(old,['approvals.read']),false,'Old identity must remain invalid');

  const partnerWindow=events(),shell={hidden:true},dashboard={hidden:true};
  let partnerUser=null,calls=[];
  partnerWindow.leogoPartnerCurrentUser=()=>partnerUser;
  partnerWindow.leogoPartnerClient={rpc:async(name)=>{calls.push(name);return {data:[],error:null}}};
  const partnerDoc={querySelector(s){return s==='#sellerShell'?shell:s==='#sellerDashboard'?dashboard:null},querySelectorAll(){return []},addEventListener(){}};
  vm.runInNewContext(read('partner/sorting-center-booking.js'),{window:partnerWindow,document:partnerDoc,console});
  partnerWindow.emit('leogo:seller-orders-rendered');await tick();
  assert.deepEqual(calls,[],'Anonymous visits must not query seller sorting');
  partnerUser={id:'seller'};partnerWindow.emit('leogo:seller-orders-rendered');await tick();
  assert.deepEqual(calls,[],'Role picker must not query seller sorting');
  shell.hidden=false;dashboard.hidden=false;partnerWindow.emit('leogo:seller-orders-rendered');await tick();
  assert.deepEqual(calls,['seller_sorting_center_options','seller_list_sorting_parcels']);
  partnerUser=null;partnerWindow.emit('leogo:seller-orders-rendered');await tick();
  assert.equal(calls.length,2);
  const admin=read('admin/index.html');
  const modules=['wallet-partner-settlement','advertisements','advert-event-actions','rent-pole-pole','rent-pole-pole-workflow'];
  for(const name of modules){
    const path='admin/'+name+'.js',source=read(path);
    new vm.Script(source,{filename:path});
    assert.ok(source.includes('gate')&&source.includes('capture(')&&source.includes('current('),path+' lacks session guard');
    assert.ok(admin.indexOf('protected-startup.js?')<admin.indexOf(name+'.js?'),path+' loaded before guard');
  }
  assert.ok(!read('partner/sorting-center-booking.js').includes('1800'),'Speculative seller startup timer');
  console.log('protected startup regression checks passed');
})().catch(error=>{console.error(error);process.exitCode=1});
