'use strict';
const assert=require('node:assert/strict'),path=require('node:path');
const {chromium}=require(process.env.LEOGO_PLAYWRIGHT_PATH||'playwright');
const root=path.join(__dirname,'..');
(async()=>{const browser=await chromium.launch({headless:true,args:['--no-sandbox']});try{
 const page=await browser.newPage({viewport:{width:390,height:844}});const errs=[];page.on('pageerror',e=>errs.push(e.message));
 await page.setContent('<div id="walletTabRent"></div>');
 await page.evaluate(()=>{
  const f=window.fixture={user:{id:'a'},paid:false,active:false,destination:{account_type:'mpesa_till',till_number:'999999',destination:'M-Pesa Till 999999'},calls:[]};
  const apps=[{id:'p',estate:'QA Estate',county:'001',sub_county:'001-01',landlord_name:'QA Landlord',landlord_account:'test-landlord',status:'verified',monthly_rent:3000,payment_frequency:'monthly',approved_terms_snapshot:{terms:'Only verified receipts count.',landlord_name:'QA Landlord',destination:'test-landlord',deposit_amount:0,schedule:[{category:'rent',due_on:'2026-12-25',amount:3000}]}}];
  const data={rent_installment_applications:apps,rent_payment_schedule:[{id:'s',application_id:'p',category:'rent',due_on:'2026-12-25',amount:3000}],rent_payment_claims:[],rent_change_requests:[],rent_landlord_settlements:[],kenya_counties:[{code:'001',name:'QA County'}],kenya_subcounties:[{code:'001-01',county_code:'001',name:'QA Subcounty'}]};
  function chain(table){let c={select(){return c},eq(){return c},order(){return c},limit(){return c},in(){return c},then(resolve){return Promise.resolve({data:table==='rent_installment_applications'?(f.user.id==='a'?apps.map(a=>({...a,status:f.active?'active':'verified'})):[]):data[table]||[],error:null}).then(resolve)},insert(row){f.calls.push({table,row});return Promise.resolve({error:null})}};return c}
  window.leogoAuth={client:{auth:{getUser:async()=>({data:{user:f.user}})},from:chain,rpc:async(name,args)=>{f.calls.push({name,args});if(name==='rent_available_counties')return{data:[{code:'001'}]};if(name==='rent_customer_payment_destination')return{data:f.active?f.destination:null};if(name==='rent_accept_terms'){f.active=true;return{error:null}}return{data:null}}}};
  window.leogoPayments={renderInstructions(el,d){el.textContent=d.destination;}};
  window.confirm=()=>true;
 });
 await page.addScriptTag({path:path.join(root,'js/rent-pole-pole-workflow.js')});
 await page.getByText('Only verified receipts count.').waitFor();
 assert.match(await page.locator('#rentWorkflowDetails').textContent(),/QA Landlord.*test-landlord/);
 await page.getByRole('button',{name:'Accept approved 12-month schedule'}).click();
 await page.getByText('M-Pesa Till 999999',{exact:true}).waitFor();
 await page.locator('summary').filter({hasText:'Payment schedule and receipts'}).click();
 await page.locator('input[name=transaction_reference]').fill('QARENT1234');
 await page.locator('input[name=amount]').fill('100');
 await page.locator('input[name=paid_on]').fill('2026-12-25');
 await page.getByRole('button',{name:'Submit M-Pesa payment for verification'}).click();
 await page.waitForFunction(()=>window.fixture.calls.some(x=>x.table==='rent_payment_claims'));
 assert.equal(await page.evaluate(()=>window.fixture.calls.find(x=>x.table==='rent_payment_claims').row.receiving_destination),'M-Pesa Till 999999');
 await page.evaluate(()=>{window.fixture.destination=null;document.dispatchEvent(new Event('leogo:authchange'))});
 await page.getByText('Rent collection is currently unavailable.',{exact:false}).waitFor();
 assert.equal(await page.locator('form[data-rent-claim]').count(),0);
 await page.evaluate(()=>{window.fixture.user={id:'b'};document.dispatchEvent(new Event('leogo:authchange'))});
 await page.waitForFunction(()=>!document.querySelector('#rentWorkflowDetails').textContent.includes('QA Estate'));
 assert.deepEqual(errs,[]);await page.close();
 console.log('Rent browser: approved terms, dedicated receiving account, receipt snapshot, pause and identity switch passed');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
