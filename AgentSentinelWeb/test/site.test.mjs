import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,existsSync} from 'node:fs';
import {resolve} from 'node:path';
const root=resolve(import.meta.dirname,'..');
const read=p=>readFileSync(resolve(root,'dist',p),'utf8');
test('all localized pages have shared navigation, descriptive metadata and explicit language submission',()=>{
 for(const lang of ['','pt/','es/'])for(const suffix of ['','facts/','installation/']){
  const html=read(lang+suffix+'index.html');
  assert.match(html,/<header class="masthead/);assert.match(html,/id="language-form"/);
  assert.match(html,/hreflang="pt-PT"/);assert.match(html,/name="description"/);
  assert.match(html,/property="og:title" content="Agent Sentinel"/);
  assert.match(html,/styles\.[a-f0-9]+\.css/);assert.match(html,/app\.[a-f0-9]+\.js/);
 }
});
test('social preview, long asset caching, real 404 and font licenses are present',()=>{
 assert.match(read('index.html'),/summary_large_image/);
 assert.match(read('_headers'),/max-age=31536000, immutable/);
 assert.match(read('404.html'),/Page not found/);
 assert.ok(existsSync(resolve(root,'dist/font-licenses/index.html')));
 assert.ok(!existsSync(resolve(root,'dist/app.js')));
 assert.ok(!existsSync(resolve(root,'dist/styles.css')));
 assert.ok(existsSync(resolve(root,'dist/fonts/HankenGrotesk.woff2')));
});
test('free offer and product facts never require purchase or activation',()=>{
 for(const lang of ['','pt/','es/']) {
  const html=read(lang+'index.html');
  const data=JSON.parse(html.match(/<script type="application\/ld\+json">(.*?)<\/script>/s)[1]);
  const app=data['@graph'].find(v=>v['@type']==='SoftwareApplication');
  assert.equal(app.isAccessibleForFree,true);assert.equal(app.offers.price,'0');
  assert.doesNotMatch(html,/data-plan|buy\.polar\.sh|15\s*€|5\s*€|7 dias de Pro/);
  assert.doesNotMatch(read(lang+'installation/index.html'),/Polar|Ativa a tua licença|Activate your licen|Activa tu licencia/);
 }
 const facts=JSON.parse(read('product.json'));
 assert.equal(facts.license_required,false);assert.equal(facts.trial,null);
 assert.equal(facts.activation_limit,null);assert.equal(facts.price_eur,0);
 assert.equal(facts.donation.optional,true);assert.equal(facts.donation.rewards,false);
});
test('terms and privacy pages describe free distribution and optional support without private details in every language and are linked from every page',()=>{
 for(const lang of ['','pt/','es/']){
  for(const doc of ['terms/','privacy/']){
   const html=read(lang+doc+'index.html');
   assert.match(html,/Bruno Bacelar/);assert.match(html,/Ko-fi/);
   assert.doesNotMatch(html,/\bNIF\b|\d{9}|\bRua\b/);
   assert.match(html,/<header class="masthead/);assert.match(html,/hreflang="pt-PT" href="https:\/\/agent-sentinel-app\.pages\.dev\/[a-z/]*(terms|privacy)\/"/);
   assert.doesNotMatch(html,/\{\{|POR CONFIRMAR|A CONFIRMAR/);
  }
  assert.match(read(lang+'terms/index.html'),/cniacc\.pt/);assert.match(read(lang+'privacy/index.html'),/cnpd\.pt/);
  for(const suffix of ['','facts/','installation/']){const html=read(lang+suffix+'index.html');assert.match(html,new RegExp('href="/'+lang+'terms/"'));assert.match(html,new RegExp('href="/'+lang+'privacy/"'));}
 }
 assert.match(read('sitemap.xml'),/\/pt\/privacy\//);
});

test('English is the default with Portuguese and Spanish routes and legacy English redirects',()=>{
 assert.match(read('index.html'), /<html lang="en"/);
 assert.match(read('pt/index.html'), /<html lang="pt-PT"/);
 assert.match(read('es/index.html'), /<html lang="es"/);
 assert.match(read('index.html'), /hreflang="x-default" href="https:\/\/agent-sentinel-app\.pages\.dev\/"/);
 assert.match(read('_redirects'), /\/en\/\* \/:splat 301/);
});
