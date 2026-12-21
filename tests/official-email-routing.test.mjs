import test from 'node:test';
import assert from 'node:assert/strict';
import { officialAlias, resolveTransport } from '../supabase/functions/send-order-email/routing.mjs';
const gmail={sender_email:'legacy@example.com',app_password:'fake-gmail-secret'};
const secrets={LEOGO_TRUEHOST_SMTP_ENABLED:'true',LEOGO_TRUEHOST_VERIFIED_ALIASES:'notification,noreply,support,marketing',LEOGO_TRUEHOST_SMTP_USER:'support@leogo.co.ke',LEOGO_TRUEHOST_SMTP_PASSWORD:'fake-truehost-secret'};
const pick=(data,routes=[],overrides={})=>resolveTransport(data,gmail,routes,key=>({...secrets,...overrides})[key]);
test('only known event categories map to official sender aliases',()=>{
  for (const kind of ['order_created','order_shipped','order_delivered','pickup_station_arrived','pickup_station_ready','test']) assert.equal(officialAlias({kind}),'notification');
  assert.equal(officialAlias({kind:'admin_security'}),'noreply');
  assert.equal(officialAlias({kind:'admin_custom',purpose:'promotion'}),'marketing');
  assert.equal(officialAlias({kind:'admin_custom'}),'support');
  assert.equal(officialAlias({kind:'credit',sender:'credit@leogo.co.ke'}),null);
});
test('defaults to existing Gmail and requires both admin selection and server verification',()=>{
  const data={kind:'order_created'};
  assert.equal(pick(data).provider,'gmail_smtp');
  assert.equal(pick(data,['notification'],{LEOGO_TRUEHOST_SMTP_ENABLED:'false'}).provider,'gmail_smtp');
  assert.equal(pick(data,['notification'],{LEOGO_TRUEHOST_VERIFIED_ALIASES:'support'}).provider,'gmail_smtp');
  assert.equal(pick(data,['notification'],{LEOGO_TRUEHOST_SMTP_USER:'untrusted@example.org'}).provider,'gmail_smtp');
  assert.equal(pick(data,['notification'],{LEOGO_TRUEHOST_SMTP_PASSWORD:''}).provider,'gmail_smtp');
  assert.equal(pick(data,['notification']).sender,'notification@leogo.co.ke');
  assert.equal(pick(data,['notification']).user,'support@leogo.co.ke');
});
test('does not invent a sender if both transports are unavailable',()=>{
  assert.equal(resolveTransport({kind:'test'},{},['notification'],()=>undefined),null);
});
test('sender injection is ignored and promotions do not switch to transactional alias',()=>{
  assert.equal(pick({kind:'admin_custom',purpose:'promotion',sender:'attacker@example.com'},['notification']).provider,'gmail_smtp');
  assert.equal(pick({kind:'admin_custom',purpose:'promotion',sender:'attacker@example.com'},['marketing']).sender,'marketing@leogo.co.ke');
});

test('partner approvals use notification only after provider verification',()=>{
  const job={kind:'admin_custom',purpose:'partner_approval'};
  assert.equal(officialAlias(job),'notification');
  assert.equal(pick(job,['notification']).sender,'notification@leogo.co.ke');
  assert.equal(pick(job,['support']).provider,'gmail_smtp');
  assert.equal(pick(job,['notification'],{LEOGO_TRUEHOST_VERIFIED_ALIASES:'support'}).provider,'gmail_smtp');
});

 test('temporary support covers known transactional categories only after explicit verification',()=>{
  const interim={LEOGO_TRUEHOST_SUPPORT_INTERIM:'true',LEOGO_TRUEHOST_VERIFIED_ALIASES:'support'};
  for(const job of [{kind:'order_created'},{kind:'pickup_station_ready'},{kind:'admin_security'},{kind:'admin_custom',purpose:'partner_approval'},{kind:'admin_custom'}]) {
    assert.equal(pick(job,['support'],interim).sender,'support@leogo.co.ke');
    assert.equal(pick(job,['notification'],interim).provider,'gmail_smtp');
    assert.equal(pick(job,['support'],{...interim,LEOGO_TRUEHOST_SMTP_USER:'info@leogo.co.ke'}).provider,'gmail_smtp');
    assert.equal(pick(job,['support'],{...interim,LEOGO_TRUEHOST_VERIFIED_ALIASES:'notification'}).provider,'gmail_smtp');
  }
  assert.equal(pick({kind:'admin_custom',purpose:'promotion'},['support'],interim).provider,'gmail_smtp');
  assert.equal(pick({kind:'unknown'},['support'],interim).provider,'gmail_smtp');
  assert.equal(pick({kind:'order_created'},['notification']).sender,'notification@leogo.co.ke');
 });
