'use strict';
// Preserve every failure: source/unit tests are independent scripts, not one runner.
const fs=require('node:fs');
const path=require('node:path');
const {spawnSync}=require('node:child_process');
const root=path.resolve(__dirname,'..');
const files=JSON.parse(fs.readFileSync(path.join(root,'tests/fixtures/regression-418-baseline.json'),'utf8'));
const additional=fs.readdirSync(path.join(root,'tests')).filter(name=>/\.(cjs|mjs)$/.test(name)&&!name.startsWith('route-delivery')&&!files.includes(name));
if(additional.length)process.stdout.write('Additional tests outside the historical 99-file baseline (run separately): '+additional.join(', ')+'\n');
const results=files.map(file=>{
 const run=spawnSync(process.execPath,[path.join(root,'tests',file)],{cwd:root,encoding:'utf8',timeout:30000,maxBuffer:4*1024*1024});
 const result={file,exitCode:run.status??1,signal:run.signal,error:run.error?.message||null,stdout:run.stdout||'',stderr:run.stderr||''};
 process.stdout.write((result.exitCode===0?'PASS ':'FAIL ')+file+'\n');
 return result;
});
const output=process.env.REGRESSION_418_OUTPUT||path.join(root,'.artifacts','regression-418-results.json');
fs.mkdirSync(path.dirname(output),{recursive:true});
const passed=results.filter(r=>r.exitCode===0).length;
fs.writeFileSync(output,JSON.stringify({total:results.length,passed,failed:results.length-passed,results},null,2));
process.stdout.write(`Existing regression files: ${passed}/${results.length} pass; ${results.length-passed} fail. Full results: ${output}\n`);
if(results.some(r=>r.exitCode!==0))process.exitCode=1;
