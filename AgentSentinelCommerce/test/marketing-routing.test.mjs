import test from 'node:test';
import assert from 'node:assert/strict';
import worker, { publicWebsiteURL } from '../worker/index.js';
const env = {PUBLIC_WEBSITE_URL:'https://agent-sentinel-app.pages.dev/'};
test('old marketing links redirect while license and trial routes remain reachable', async () => {
  const root = await worker.fetch(new Request('https://old.example/'), env);
  assert.equal(root.status,301);
  assert.equal(root.headers.get('location'),'https://agent-sentinel-app.pages.dev/');
  const config = await worker.fetch(new Request('https://old.example/api/config'),env);
  assert.equal(config.status,200);
  assert.equal((await config.json()).sales_enabled,false);
  const trial = await worker.fetch(new Request('https://old.example/api/trial',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({installation_id:'46a6ec49-24ac-454f-920a-3e6f90e974a9'})}),env);
  assert.equal(trial.status,503);
  assert.equal((await trial.json()).error,'setup_pending');
});
test('marketing destination cannot redirect to an unrelated or insecure site', () => {
  for (const target of ['https://evil.example','http://agent-sentinel-app.pages.dev/','https://user:password@agent-sentinel-app.pages.dev/','invalid']) assert.equal(publicWebsiteURL({PUBLIC_WEBSITE_URL:target}),null);
});
