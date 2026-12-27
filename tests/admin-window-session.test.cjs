'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const js=fs.readFileSync('admin/admin.js','utf8');
const start=js.indexOf("const ADMIN_AUTH_STORAGE_KEY ="),end=js.indexOf("const db = supabaseFactory",start);
assert.ok(start>=0&&end>start);
const key='leogo-admin-window-auth-v1';
const session=new Map([[key,'stale-token'],[key+'-code-verifier','stale-code'],[key+'-user','stale-user'],['leogo-admin-route-v1','route']]);
const local=new Map([['leogo-staff-auth-v2','staff-token'],['customer-token','customer-token'],['partner-token','partner-token']]);
function storage(map){return {getItem:k=>map.get(k)??null,setItem:(k,v)=>map.set(k,v),removeItem:k=>map.delete(k)}}
function make(type,blocked=false){
 const window={get sessionStorage(){if(blocked)throw Error('storage blocked');return storage(session)},localStorage:storage(local),performance:{getEntriesByType:()=>[{type}]}};
 return vm.runInNewContext(js.slice(start,end)+';adminAuthStorage;',{window});
}
const first=make('navigate');
for(const suffix of ['','-code-verifier','-user'])assert.equal(first.getItem(key+suffix),null);
assert.equal(session.get('leogo-admin-route-v1'),'route');
first.setItem(key,'new-token');
assert.equal(make('reload').getItem(key),'new-token');
assert.equal(make('back_forward').getItem(key),null);
first.setItem(key,'fresh-token');
first.removeItem(key);assert.equal(first.getItem(key),null);
const fallback=make('navigate',true);fallback.setItem(key,'ephemeral');
assert.equal(fallback.getItem(key),'ephemeral');
assert.equal(make('reload',true).getItem(key),null);
assert.deepEqual([...local],[['leogo-staff-auth-v2','staff-token'],['customer-token','customer-token'],['partner-token','partner-token']]);
assert.match(js,/storageKey: ADMIN_AUTH_STORAGE_KEY,\s*storage: adminAuthStorage/);
assert.doesNotMatch(fs.readFileSync('admin/shipping-moq.js','utf8'),/createClient|leogo-staff-auth-v2/);
console.log('Admin session storage policy passed: reload, fresh navigation, isolated portals and blocked storage.');
