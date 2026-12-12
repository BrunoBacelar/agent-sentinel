import test from 'node:test';
import assert from 'node:assert/strict';
import {publicConfiguration} from '../worker/service.js';
test('update discovery exposes a version and official release URL without secrets',()=>{
 const c=publicConfiguration({LATEST_VERSION:'1.0.1',POLAR_ACCESS_TOKEN:'secret',RECEIPT_PRIVATE_JWK:'private'});
 assert.equal(c.latest_version,'1.0.1');
 assert.equal(c.update_url,'https://github.com/BrunoBacelar/agent-sentinel-releases/releases/latest');
 assert.equal(JSON.stringify(c).includes('secret'),false);
});
