import test from 'node:test';
import assert from 'node:assert/strict';
import {api, checkoutURL, donationURL, publicConfiguration} from '../worker/service.js';
test('free distribution overrides old sales flags and retires trials without touching existing receipts',async()=>{
 const env={DISTRIBUTION:'free',SALES_ENABLED:'true',LATEST_VERSION:'1.0.3',POLAR_LIFETIME_CHECKOUT_URL:'https://buy.polar.sh/old',POLAR_ANNUAL_CHECKOUT_URL:'https://buy.polar.sh/old'};
 const config=publicConfiguration(env);
 assert.equal(config.sales_enabled,false);assert.equal(config.trial_available,false);
 assert.equal(config.trial_days,0);assert.equal(config.activation_limit,null);
 assert.equal(checkoutURL('lifetime',env),null);assert.equal(checkoutURL('annual',env),null);
 const health=await api(new Request('https://example/api/health'),env);
 assert.equal(health.status,200);assert.equal((await health.json()).status,'ok');
 const trial=await api(new Request('https://example/api/trial',{method:'POST'}),env);
 assert.equal(trial.status,410);assert.equal((await trial.json()).error,'trial_retired');
});

test('donation destinations only use public HTTPS Ko-fi profiles',()=>{
 assert.equal(donationURL({DONATION_URL:"https://ko-fi.com/agentsentinel"}),"https://ko-fi.com/agentsentinel");
 for(const url of ["https://evil.example/agentsentinel","https://ko-fi.com/","https://secret@ko-fi.com/agentsentinel","http://ko-fi.com/agentsentinel"]) assert.equal(donationURL({DONATION_URL:url}),null);
});
