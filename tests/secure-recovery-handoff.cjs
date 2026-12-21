const {test}=require('node:test');
const assert=require('node:assert/strict');
const {allowedRedirect,parseRecoveryTarget,init}=require('../auth/recovery/recovery.js');
const origin='https://dzdciuqkqixwutvtfotj.supabase.co';
const token='a'.repeat(64);
const build=(redirect, type='recovery')=>origin+'/auth/v1/verify?'+new URLSearchParams({token,type,redirect_to:redirect});
const fragment=(url)=>'#next='+encodeURIComponent(url);
const good='https://leogo.co.ke/?mode=reset-password';
test('existing customer, partner, staff and admin routes on both approved hosts',()=>{
  for(const base of ['https://leogo.co.ke','https://leogo-arch.github.io/LEOGO-DIGITAL-MARKET-V2']){
    for(const path of ['/?mode=reset-password','/partner/?mode=reset-password','/staff/?recovery=1','/admin/recover.html']){
      const url=build(base+path); assert.equal(parseRecoveryTarget(fragment(url)),url);
    }
  }
});
test('rejects wrong project, protocol, path, token, type, duplicate parameters, and cross-site redirect',()=>{
  for(const url of [build(good).replace(origin,'https://attacker.example'),build(good).replace('https:','http:'),build(good).replace('/auth/v1/verify','/auth/v1/logout'),build(good,'signup'),build(good).replace(token,'x'),build(good)+'&type=recovery',build(good)+'&redirect_to=https://evil.example',build('https://evil.example/?mode=reset-password'),build('https://leogo.co.ke.evil.example/?mode=reset-password'),build('https://leogo.co.ke/admin/'),build('https://leogo.co.ke/staff/?recovery=1&next=https://evil.example'),build('https://leogo.co.ke@evil.example/')]) assert.equal(parseRecoveryTarget(fragment(url)),null,url);
  assert.equal(parseRecoveryTarget(''),null);
  assert.equal(parseRecoveryTarget(fragment(build(good))+'&next=foo'),null);
});
test('page load and synthetic clicks never consume token; genuine click navigates once',()=>{
  let click, navigations=[], scrubbed=[];
  const button={disabled:true,addEventListener:(name,fn)=>{assert.equal(name,'click');click=fn;}};
  const status={textContent:''};
  const url=build(good);
  const win={location:{hash:fragment(url),pathname:'/auth/recovery/',replace:value=>navigations.push(value)},history:{replaceState:(...args)=>scrubbed.push(args)}};
  init(win,{getElementById:id=>id==='continueReset'?button:status});
  assert.deepEqual(scrubbed,[[null,'','/auth/recovery/']]);
  assert.equal(button.disabled,false);
  assert.deepEqual(navigations,[]);
  click({isTrusted:false});assert.deepEqual(navigations,[]);
  click({isTrusted:true});click({isTrusted:true});
  assert.deepEqual(navigations,[url]);assert.equal(button.disabled,true);
});
test('malformed link and failed history scrub keep navigation disabled',()=>{
  for(const [hash,fail] of [['#next=garbage',false],[fragment(build(good)),true]]){
    const button={disabled:true,addEventListener:()=>assert.fail('must not bind')};
    const win={location:{hash,pathname:'/auth/recovery/',replace:()=>assert.fail('must not navigate')},history:{replaceState:()=>{if(fail)throw Error('history');}}};
    init(win,{getElementById:id=>id==='continueReset'?button:{textContent:''}});assert.equal(button.disabled,true);
  }
});
