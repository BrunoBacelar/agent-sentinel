import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { api, rateLimit } from '../worker/service.js';
function db() {
 const sqlite=new DatabaseSync(':memory:');
 return {prepare(sql) {let args=[];return {bind(...values){args=values;return this;},async run(){return sqlite.prepare(sql).run(...args);},async first(){return sqlite.prepare(sql).get(...args);}};},sqlite};
}
const id='46a6ec49-24ac-454f-920a-3e6f90e974a9';
const request=()=>new Request('https://example/api/license/receipt',{method:'POST',headers:{'cf-connecting-ip':'192.0.2.1','content-type':'application/json'},body:JSON.stringify({installation_id:id,key:'test-license',activation_id:id})});
test('durable atomic quota returns 429 before any Polar request',async()=>{
 const DB=db(),env={DB,RECEIPT_PRIVATE_JWK:'private-test-salt'};
 for(let i=0;i<6;i++)assert.equal(await rateLimit(request(),{installation_id:id},env,1000),null);
 const blocked=await rateLimit(request(),{installation_id:id},env,1000);
 assert.equal(blocked.status,429);assert.ok(Number(blocked.headers.get('retry-after'))>0);
 const serialized=JSON.stringify(DB.sqlite.prepare('SELECT * FROM rate_limits').all());
 assert.equal(serialized.includes('192.0.2.1'),false);
 assert.equal(serialized.includes(id),false);
 assert.equal(await rateLimit(request(),{installation_id:id},env,1060),null);
});
test('changing device identifiers cannot bypass the shared IP budget',async()=>{
 const DB=db(),env={DB,RECEIPT_PRIVATE_JWK:'private-test-salt'};
 let final;
 for(let i=0;i<31;i++)final=await rateLimit(request(),{installation_id:crypto.randomUUID()},env,1000);
 assert.equal(final.status,429);
});
test('rate limiter fails closed without trusted edge identity or durable database',async()=>{
 const noIP=new Request('https://example/api/trial');
 assert.equal((await rateLimit(noIP,{installation_id:id},{DB:db(),RECEIPT_PRIVATE_JWK:'salt'})).status,503);
 assert.equal((await rateLimit(request(),{installation_id:id},{})).status,503);
});
