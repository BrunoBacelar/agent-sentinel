import test from 'node:test';
import assert from 'node:assert/strict';
import { DAY, api, trialReceipt, licenseClaims, paidReceipt, signReceipt, checkoutURL, publicConfiguration } from '../worker/service.js';
const device='46a6ec49-24ac-454f-920a-3e6f90e974a9';
const activation='8d4f48ab-7908-443c-a3eb-7597b5a46cad';
const keys=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
const jwk=await crypto.subtle.exportKey('jwk',keys.privateKey);
const env={ RECEIPT_PRIVATE_JWK:JSON.stringify(jwk), POLAR_ORGANIZATION_ID:'org',POLAR_LIFETIME_BENEFIT_ID:'life',POLAR_ANNUAL_BENEFIT_ID:'annual',POLAR_ACCESS_TOKEN:'test-only' };
const decode=s=>Buffer.from(s,'base64url');
const license={id:'license',organization_id:'org',status:'granted',benefit_id:'life',limit_activations:2,expires_at:null,activation:{id:activation,label:'Agent Sentinel '+device}};
const input={installation_id:device,activation_id:activation,key:'test-key-value'};
function fakeDB(){const rows=new Map();return {prepare(sql){return {bind(...args){return {async run(){if(!rows.has(args[0]))rows.set(args[0],{started_at:args[1],expires_at:args[2]});},async first(){return rows.get(args[0]);}};}};}};}
test('trial cannot restart or extend the seven days for the same installation',async()=>{
 const e={...env,DB:fakeDB()}; const first=await (await trialReceipt({installation_id:device},e,1000)).json();
 const later=await (await trialReceipt({installation_id:device},e,1000+6*DAY)).json();
 assert.equal(JSON.parse(decode(first.receipt.payload)).valid_until,1000+7*DAY);
 assert.equal(JSON.parse(decode(later.receipt.payload)).valid_until,1000+7*DAY);
 assert.equal((await trialReceipt({installation_id:device},e,1000+7*DAY)).status,403);
});
test('receipts verify and payload changes invalidate the signature',async()=>{
 const signed=await signReceipt({aud:'agent-sentinel',plan:'trial'},env);
 assert.equal(await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},keys.publicKey,decode(signed.signature),new TextEncoder().encode(signed.payload)),true);
 assert.equal(await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},keys.publicKey,decode(signed.signature),new TextEncoder().encode(signed.payload+'a')),false);
});
test('only scoped active licenses for the matching device receive rights',()=>{
 assert.equal(licenseClaims(license,input,env,1000).valid_until,null);
 for(const patch of [{organization_id:'other'},{benefit_id:'unknown'},{status:'revoked'},{limit_activations:null},{activation:{id:activation,label:'another-device'}},{expires_at:'garbage'}]){
  assert.throws(()=>licenseClaims({...license,...patch},input,env,1000));
 }
});
test('annual offline validity is bounded and cannot exceed provider expiry',()=>{
 const claims=licenseClaims({...license,benefit_id:'annual'},input,env,1000);
 assert.equal(claims.valid_until,1000+7*DAY);
 assert.equal(licenseClaims({...license,benefit_id:'annual',expires_at:new Date(1500*1000).toISOString()},input,env,1000).valid_until,1500);
});
test('provider outages differ from a revoked or invalid key',async()=>{
 const unavailable=await paidReceipt(input,env,async()=>{throw Error('network');}); assert.equal(unavailable.status,503);
 const invalid=await paidReceipt(input,env,async()=>new Response('',{status:404})); assert.equal(invalid.status,403);
 const valid=await paidReceipt(input,env,async()=>new Response(JSON.stringify(license))); assert.equal(valid.status,200);
});
test('missing setup never creates fake licenses or exposes secrets',async()=>{
 assert.equal((await trialReceipt({installation_id:device},{},1000)).status,503);
 assert.equal((await paidReceipt(input,{})).status,503);
 assert.equal(JSON.stringify(publicConfiguration(env)).includes('test-only'),false);
 assert.equal(JSON.stringify(publicConfiguration(env)).includes(jwk.d),false);
});
test('checkout stays off by default and only permits configured Polar destinations',()=>{
 assert.equal(checkoutURL('lifetime',{}),null);
 assert.equal(checkoutURL('lifetime',{SALES_ENABLED:'true',POLAR_LIFETIME_CHECKOUT_URL:'https://evil.example'}),null);
 assert.equal(checkoutURL('lifetime',{SALES_ENABLED:'true',POLAR_LIFETIME_CHECKOUT_URL:'https://buy.polar.sh/polar_test_checkout'}),'https://buy.polar.sh/polar_test_checkout');
});
test('malformed identifiers, oversized inputs and wrong methods are rejected',async()=>{
 assert.equal((await api(new Request('https://example/api/trial',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({installation_id:'bad'})}),env)).status,400);
 assert.equal((await api(new Request('https://example/api/trial',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({installation_id:device,padding:'x'.repeat(9000)})}),env)).status,400);
 assert.equal((await api(new Request('https://example/api/trial'),env)).status,405);
});

test('server configuration errors never revoke a valid license',async()=>{
 assert.equal((await paidReceipt(input,env,async()=>new Response('',{status:403}))).status,503);
 const db={prepare(){throw new Error('database unavailable');}};
 const req=new Request('https://example/api/trial',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({installation_id:device})});
 assert.equal((await api(req,{...env,DB:db})).status,503);
});
