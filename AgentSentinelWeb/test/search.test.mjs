import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../dist/_worker.js',import.meta.url),'utf8');
const {default:worker}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
const base='https://agent-sentinel-app.pages.dev';
async function usingFetch(mock,run){const original=globalThis.fetch;globalThis.fetch=mock;try{return await run();}finally{globalThis.fetch=original;}}
test('unrelated routes retain static asset handling',async()=>{
 const response=await worker.fetch(new Request(base+'/en/installation/'),{ASSETS:{fetch:r=>new Response(new URL(r.url).pathname)}});
 assert.equal(await response.text(),'/en/installation/');
});
test('discovery and HEAD requests never spend a search request',async()=>{
 await usingFetch(()=>{throw Error('Unexpected upstream request');},async()=>{
  const help=await worker.fetch(new Request(base+'/.well-known/search'),{});
  assert.match(await help.text(),/HTTP QUERY/);
  const head=await worker.fetch(new Request(base+'/.well-known/search?q=hotspot',{method:'HEAD'}),{});
  assert.equal(await head.text(),'');
 });
});
test('GET returns sourced Markdown from the real Cloudflare response shape',async()=>{
 await usingFetch(async(url,options)=>{
  assert.match(url,/search\.ai\.cloudflare\.com\/search$/);
  assert.equal(JSON.parse(options.body).messages[0].content,'closed lid');
  return Response.json({success:true,result:{chunks:[{text:'## Published capability\nExternal display and charger.',item:{key:base+'/en/facts/',metadata:{title:'Product facts'}}}]}});
 },async()=>{
  const response=await worker.fetch(new Request(base+'/.well-known/search?q=closed+lid'),{});
  assert.match(response.headers.get('Content-Type'),/text\/markdown/);
  assert.equal(response.headers.get('X-Agent-Search-Source'),'cloudflare-ai-search');
  assert.match(await response.text(),/Source: https:\/\/agent-sentinel-app\.pages\.dev\/en\/facts\//);
 });
});
test('quota failures preserve search in Portuguese, English and Spanish',async()=>{
 await usingFetch(async()=>new Response('Quota exceeded',{status:429}),async()=>{
  for(const [method,query] of [['GET','tampa'],['QUERY','hotspot'],['POST','licencia']]){
   const url=base+'/.well-known/search'+(method==='GET'?'?q='+query:'');
   const options=method==='GET'?{}:{method,headers:{'Content-Type':'application/json'},body:JSON.stringify({q:query})};
   const response=await worker.fetch(new Request(url,options),{});
   assert.equal(response.status,200);
   assert.equal(response.headers.get('X-Agent-Search-Source'),'site-index');
   assert.match(await response.text(),/Source: https:\/\/agent-sentinel-app\.pages\.dev\//);
  }
 });
});
test('plain text QUERY works and foreign indexed URLs are never returned',async()=>{
 await usingFetch(async()=>Response.json({result:{chunks:[{text:'Unrelated source',item:{key:'https://example.com/private'}}]}}),async()=>{
  const response=await worker.fetch(new Request(base+'/.well-known/search',{method:'QUERY',headers:{'Content-Type':'text/plain'},body:'hotspot'}),{});
  const text=await response.text();assert.match(text,/Agent Sentinel/);assert.doesNotMatch(text,/example\.com/);
 });
});
test('invalid methods, malformed JSON and oversized queries fail before upstream access',async()=>{
 await usingFetch(()=>{throw Error('Unexpected upstream request');},async()=>{
  const cases=[['DELETE','',405],['QUERY','{"q":true}',400],['POST','{broken',400],['QUERY','x'.repeat(2049),413]];
  for(const [method,body,status] of cases){
   const response=await worker.fetch(new Request(base+'/.well-known/search',{method,headers:{'Content-Type':'application/json'},body:body||undefined}),{});
   assert.equal(response.status,status);
  }
 });
});
