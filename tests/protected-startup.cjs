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
  // Rent workflow must replace the waiting status after a verified, empty read.
  let rentLoad,rentClear,rentAllowed=false,rentReads=0,rentResult={data:[],error:null};
  const rentNote={textContent:'',setAttribute(){}};
  const rentBox={textContent:'',before(){},addEventListener(){},replaceChildren(){this.textContent=''}};
  const rentControls={innerHTML:'',addEventListener(){},replaceChildren(){this.innerHTML=''}};
  const rentDoc={getElementById:id=>id==='adminRentPolePole'?{append(){}}:null,querySelector(){return null},createElement:tag=>tag==='p'?rentNote:tag==='section'?rentControls:rentBox};
  const rentDb={rpc:async()=>({error:{message:'Super Admin access required'}}),from(){rentReads++;return {select(){return this},order(){return this},limit(){return Promise.resolve(rentResult)}}}};
  const rentGate={capture:()=>rentAllowed?{userId:'admin',epoch:1}:null,current:()=>rentAllowed,watch(_permissions,load,clear){rentLoad=load;rentClear=clear;clear()}};
  vm.runInNewContext(read('admin/rent-pole-pole-workflow.js'),{window:{leogoAdminDb:rentDb,leogoProtectedAdmin:rentGate},document:rentDoc,location:{hostname:'production'},console});
  assert.match(rentNote.textContent,/Waiting for verified Admin access/);
  await rentLoad();assert.equal(rentReads,0);
  rentAllowed=true;await rentLoad();assert.equal(rentNote.textContent,'Rent workflow up to date.');assert.equal(rentBox.textContent,'No applications yet.');
  rentNote.textContent='Action recorded.';await rentLoad({preserveConfirmation:true});assert.equal(rentNote.textContent,'Action recorded.');
  rentResult={data:null,error:{message:'Temporary failure'}};await rentLoad();assert.match(rentNote.textContent,/Workflow unavailable/);
  rentAllowed=false;rentClear();assert.match(rentNote.textContent,/Waiting for verified Admin access/);
  // Cyber selection is synchronous through the same Admin router as Reports.
  // A slow module load must not reactivate Cyber after the user moves on.
  const adminCore=read('admin/admin.js'),cyberSource=read('admin/cyber.js');
  const navStart=adminCore.indexOf('  const changeView = (view, settingsTab');
  const navEnd=adminCore.indexOf('  const changePremiumAdminTab',navStart);
  assert.ok(navStart>0&&navEnd>navStart);
  const makeClass=()=>{const active=new Set();return {toggle(name,value){if(value)active.add(name);else active.delete(name)},contains:name=>active.has(name)}};
  const panels=['cyber','reports'].map(view=>({dataset:{adminPanel:view},hidden:false,classList:makeClass()}));
  const buttons=['cyber','reports'].map(view=>({dataset:{adminView:view},classList:makeClass()}));
  const title={textContent:''},breadcrumb={textContent:''};let resolveCyber,navErrors=0;
  const navigation={document:{querySelectorAll:s=>s==='.admin-panel'?panels:buttons},
    $:s=>s==='#adminPageTitle'?title:s==='#adminBreadcrumb'?breadcrumb:s==='.admin-panel.active'?panels.find(p=>p.classList.contains('active')):null,
    viewAllowed:view=>view==='cyber'||view==='reports',viewTitles:{cyber:'Cyber Services',reports:'Reports'},
    globalStatus(){navErrors++},friendlyError:e=>e.message,initializeReports:async()=>{},stopSupportChatPolling(){},rememberAdminRoute(){},closeSidebar(){},
    window:{scrollTo(){},leogoRefreshCyberAdmin:()=>new Promise(r=>resolveCyber=r)}};
  vm.createContext(navigation);vm.runInContext(adminCore.slice(navStart,navEnd)+';this.navigate=changeView;',navigation);
  navigation.navigate('cyber');assert.equal(title.textContent,'Cyber Services');assert.ok(panels[0].classList.contains('active'));
  navigation.navigate('reports');assert.equal(title.textContent,'Reports');
  resolveCyber();await tick();
  assert.equal(title.textContent,'Reports');assert.ok(panels[1].classList.contains('active'));assert.equal(panels[0].classList.contains('active'),false);assert.equal(navErrors,0);
  assert.match(cyberSource,/button\.dataset\.adminView='cyber'/);
  assert.doesNotMatch(cyberSource,/client\.auth\.getSession|adminPageTitle|openCyberAdmin=async|scrollTo\(/);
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
