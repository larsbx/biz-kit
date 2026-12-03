import {consentBoundary,matches} from '../src/consent.mjs';
// JSON stand-in for canonical CBOR; cryptographic operations use actual WebCrypto.
const enc=x=>new TextEncoder().encode(JSON.stringify(x));
const dec=x=>JSON.parse(new TextDecoder().decode(x));
const clone=structuredClone;
const core={chapter_id:'c',type:'TaskStartedV1',signers:[{key_id:'k'}],payload:{tenant_id:'t',project_id:'p',task_id:'a',expected_version:1}};
const ctx={principal:'person',device:'k',workspace:'c/t/p',version:1,session:1};
// Extracted predicate from merged device.js for these flat test cases.
const baseline=(c,e)=>c.signers?.length===1&&c.signers[0].key_id===e.keyId&&c.type===e.type&&(e.chapter===undefined||c.chapter_id===e.chapter)&&Object.entries(e.payload).every(([k,v])=>c.payload?.[k]===v);
const expected={keyId:'k',type:core.type,payload:{task_id:'a',expected_version:1}};
let passed=0; const log=[];
function check(name,value){if(!value)throw Error(name);passed++;log.push('PASS '+name);}
async function fixture({guard=matches}={}){
 const pair=await crypto.subtle.generateKey({name:'Ed25519'},false,['sign','verify']);
 let live=clone(ctx), signed=[], submitted=[], confirms=0, allow=true, confirmHook=async()=>true;
 const exec=consentBoundary({decode:dec,encode:enc,guard,current:()=>live,sign:async b=>{const s=await crypto.subtle.sign('Ed25519',pair.privateKey,b);signed.push({b,s});return s;},submit:async(id,s)=>{submitted.push({id,s});return {accepted:allow};},confirm:async c=>{confirms++;return confirmHook(c);}});
 return {exec,pair,signed,submitted,change:()=>live={...live,version:2},deny:()=>allow=false,onConfirm:f=>confirmHook=f,confirmCount:()=>confirms,intent:(extra={})=>({id:1,origin:'human-final-act',context:clone(ctx),cores:[clone(core)],governance:false,...extra}),held:(...cs)=>({id:'held',commands:cs.map(enc)})};
}
try {
 let f=await fixture(); const button=document.getElementById('act'); let run;button.onclick=()=>run=f.exec(f.intent(),async()=>f.held(core));button.click();let r=await run;
 check('ordinary act signs once, no confirmation',r.kind==='recorded'&&f.signed.length===1&&f.confirmCount()===0);
 check('non-extractable key; actual signature verifies exact bytes',!f.pair.privateKey.extractable&&await crypto.subtle.verify('Ed25519',f.pair.publicKey,f.signed[0].s,enc(core)));
 for(const [name,mutate] of Object.entries({type:c=>c.type='TaskCancelledV1',signer:c=>c.signers[0].key_id='other',chapter:c=>c.chapter_id='other',project:c=>c.payload.project_id='other',version:c=>c.payload.expected_version=2,extra:c=>c.payload.extra='unreviewed',task:c=>c.payload.task_id='b'})){
   f=await fixture();let c=clone(core);mutate(c);r=await f.exec(f.intent(),async()=>f.held(c));check(name+' substitution zero signatures',r.kind==='substitution'&&f.signed.length===0&&f.submitted.length===0);
   if(['chapter','project','extra'].includes(name))check('merged subset predicate accepts '+name,baseline(c,expected));
 }
 f=await fixture();r=await f.exec(f.intent(),async()=>{f.change();return f.held(core)});check('state change during prepare',r.kind==='stale'&&!f.signed.length);
 f=await fixture();let release;let first=f.exec(f.intent(),()=>new Promise(resolve=>release=resolve));r=await f.exec(f.intent(),async()=>f.held(core));check('duplicate while busy',r.kind==='duplicate');release(f.held(core));await first;r=await f.exec(f.intent(),async()=>f.held(core));check('same click after completion',r.kind==='duplicate'&&f.signed.length===1);
 f=await fixture();r=await f.exec(f.intent({origin:'assistant-prefill'}),async()=>f.held(core));check('assistant prefill inert',r.kind==='inert'&&!f.signed.length);
 r=await f.exec(f.intent(),async()=>f.held(core));check('later explicit act signs',r.kind==='recorded'&&f.signed.length===1);
 f=await fixture();f.onConfirm(async()=>false);r=await f.exec(f.intent({governance:true}),async()=>f.held(core));check('governance cancel no signature',r.kind==='cancelled'&&f.confirmCount()===1&&!f.signed.length);
 f=await fixture();f.onConfirm(async()=>{f.change();return true});r=await f.exec(f.intent({governance:true}),async()=>f.held(core));check('stale while governance confirms',r.kind==='stale'&&!f.signed.length);
 f=await fixture();r=await f.exec(f.intent({governance:true}),async()=>f.held(core));check('governance confirmed',r.kind==='recorded'&&f.confirmCount()===1&&f.signed.length===1);
 f=await fixture();let c2=clone(core);c2.payload.task_id='b';r=await f.exec(f.intent({cores:[core,c2]}),async()=>f.held(core,c2));check('batch requires confirmation',r.kind==='recorded'&&f.confirmCount()===1&&f.signed.length===2);
 f=await fixture();r=await f.exec(f.intent({cores:[core,c2]}),async()=>f.held(core,core));check('batch substitution rejected before any signature',r.kind==='substitution'&&!f.signed.length);
 f=await fixture();f.deny();r=await f.exec(f.intent(),async()=>f.held(core));check('ledger refusal distinct from signature absence',r.kind==='ledger-refused'&&f.signed.length===1);
 f=await fixture({guard:()=>true});let changed=clone(core);changed.payload.task_id='b';r=await f.exec(f.intent(),async()=>f.held(changed));check('negative control guard bypass signs wrong act',r.kind==='recorded'&&f.signed.length===1);
 document.getElementById('result').textContent=log.join('\n')+'\nPASS '+passed+' assertions';
}catch(e){document.getElementById('result').textContent=log.join('\n')+'\nFAIL '+e.stack;}
