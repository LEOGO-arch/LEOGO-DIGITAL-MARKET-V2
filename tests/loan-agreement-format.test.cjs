const test=require('node:test');const assert=require('node:assert/strict');const vm=require('node:vm');const fs=require('node:fs');
const source=fs.readFileSync('js/loan-agreement-format.js','utf8');
function setup(){
 const tags=[];const make=(tag,text='')=>({tag,text,children:[],classList:{add(){}},append(...nodes){this.children.push(...nodes);},replaceChildren(){this.children=[];}});
 const document={createElement(tag){tags.push(tag);return make(tag);},createTextNode(text){return make('#text',text);}};
 const context={window:{},document,Event:class{}};vm.runInNewContext(source,context);
 return {format:context.window.leogoLoanAgreementFormat,tags,make};
}
test('bold italic and underline show in preview and unsafe markup remains text',()=>{
 const {format,tags,make}=setup();const host=make('div');format.render(host,'## Agreement\n**Bold** *Italic* <u>Underlined</u> <img src=x onerror=alert(1)>');
 assert.ok(tags.includes('strong'));assert.ok(tags.includes('em'));assert.ok(tags.includes('u'));assert.ok(!tags.includes('img'));assert.match(JSON.stringify(host),/<img src=x/);
 assert.equal(format.plain('**Bold** <u>Underlined</u>'),'Bold Underlined');
});
test('underlining action wraps selected text without injecting HTML into DOM',()=>{
 const {format}=setup();const input={value:'Loan terms',selectionStart:0,selectionEnd:4,focus(){},dispatchEvent(){},setRangeText(text,a,b){this.value=this.value.slice(0,a)+text+this.value.slice(b);}};
 format.apply(input,'underline');assert.equal(input.value,'<u>Loan</u> terms');
});
test('published agreement version IDs are in consent fingerprint and server payload',()=>{
 const j=fs.readFileSync('js/loans.js','utf8');
 assert.match(j,/get_loan_simulation_terms/);assert.match(j,/pair\?\.master\.id,pair\?\.product\.id/);assert.match(j,/application_master_terms_id:currentAgreement\(\)\?\.master\.id/);assert.match(j,/application_product_terms_id:currentAgreement\(\)\?\.product\.id/);assert.match(j,/renderAgreementTerms\(\)/);
});
