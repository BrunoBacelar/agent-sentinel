const encoder = new TextEncoder();
export const SUPPORT = 'bruno_bacelar@outlook.com';
export const DAY = 86400;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const checkoutHosts = new Set(['polar.sh', 'buy.polar.sh', 'checkout.polar.sh']);

export function base64url(bytes) {
  return btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}
export async function deviceHash(device) {
  return base64url(await crypto.subtle.digest('SHA-256', encoder.encode('agent-sentinel:' + device)));
}
export function json(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
}
export async function readInput(request) {
  if (!request.headers.get('content-type')?.toLowerCase().startsWith('application/json')) throw new Error('invalid_request');
  const reader = request.body?.getReader();
  if (!reader) throw new Error('invalid_request');
  const pieces = []; let length = 0;
  while (true) {
    const { value, done } = await reader.read(); if (done) break;
    length += value.byteLength;
    if (length > 8192) { await reader.cancel(); throw new Error('invalid_request'); }
    pieces.push(value);
  }
  const bytes = new Uint8Array(length); let offset = 0;
  for (const piece of pieces) { bytes.set(piece, offset); offset += piece.length; }
  const value = JSON.parse(new TextDecoder().decode(bytes));
  if (!value || Array.isArray(value) || !uuid.test(value.installation_id ?? '')) throw new Error('invalid_request');
  return value;
}
export async function signReceipt(claims, env) {
  const jwk = JSON.parse(env.RECEIPT_PRIVATE_JWK);
  const key = await crypto.subtle.importKey('jwk', jwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const payload = base64url(encoder.encode(JSON.stringify(claims)));
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, encoder.encode(payload));
  return { payload, signature: base64url(signature) };
}
export async function trialReceipt(input, env, now = Math.floor(Date.now() / 1000)) {
  if (!env.DB || !env.RECEIPT_PRIVATE_JWK) return json({ error: 'setup_pending' }, 503);
  await env.DB.prepare('DELETE FROM trials WHERE expires_at < ?').bind(now - 365 * DAY).run();
  const hash = await deviceHash(input.installation_id);
  await env.DB.prepare('INSERT OR IGNORE INTO trials (device_hash, started_at, expires_at) VALUES (?, ?, ?)').bind(hash, now, now + 7 * DAY).run();
  const row = await env.DB.prepare('SELECT started_at, expires_at FROM trials WHERE device_hash = ?').bind(hash).first();
  if (!row || row.expires_at <= now) return json({ error: 'trial_expired' }, 403);
  const receipt = await signReceipt({ v: 1, aud: 'agent-sentinel', plan: 'trial', installation_id: input.installation_id, issued_at: now, valid_until: row.expires_at }, env);
  return json({ receipt });
}
export function licenseClaims(license, input, env, now = Math.floor(Date.now() / 1000)) {
  if (license.organization_id !== env.POLAR_ORGANIZATION_ID || license.status !== 'granted') throw new Error('license_invalid');
  const plan = license.benefit_id === env.POLAR_LIFETIME_BENEFIT_ID ? 'lifetime' : license.benefit_id === env.POLAR_ANNUAL_BENEFIT_ID ? 'annual' : null;
  if (!plan || !license.activation || license.activation.id !== input.activation_id || license.activation.label !== 'Agent Sentinel ' + input.installation_id) throw new Error('license_invalid');
  if (license.limit_activations !== 2) throw new Error('license_configuration_invalid');
  const expiry = license.expires_at ? Math.floor(Date.parse(license.expires_at) / 1000) : null;
  if (expiry !== null && (!Number.isFinite(expiry) || expiry <= now)) throw new Error('license_invalid');
  return { v: 1, aud: 'agent-sentinel', plan, installation_id: input.installation_id, organization_id: license.organization_id,
    benefit_id: license.benefit_id, activation_id: input.activation_id, license_id: license.id,
    issued_at: now, valid_until: plan === 'lifetime' ? expiry : Math.min(now + 7 * DAY, expiry ?? Infinity) };
}
export async function paidReceipt(input, env, fetcher = fetch) {
  if (!env.POLAR_ACCESS_TOKEN || !env.POLAR_ORGANIZATION_ID || !env.POLAR_LIFETIME_BENEFIT_ID || !env.POLAR_ANNUAL_BENEFIT_ID || !env.RECEIPT_PRIVATE_JWK) return json({ error: 'setup_pending' }, 503);
  if (typeof input.key !== 'string' || input.key.length < 8 || input.key.length > 512 || !uuid.test(input.activation_id ?? '')) return json({ error: 'invalid_request' }, 400);
  let response;
  try {
    response = await fetcher('https://api.polar.sh/v1/license-keys/validate', {
      method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ' + env.POLAR_ACCESS_TOKEN },
      body: JSON.stringify({ key: input.key, organization_id: env.POLAR_ORGANIZATION_ID, activation_id: input.activation_id }),
      signal: AbortSignal.timeout(10000)
    });
  } catch { return json({ error: 'verification_unavailable' }, 503); }
  if (response.status === 404 || response.status === 422) return json({ error: 'license_invalid' }, 403);
  if (!response.ok) return json({ error: 'verification_unavailable' }, 503);
  try {
    const claims = licenseClaims(await response.json(), input, env);
    return json({ receipt: await signReceipt(claims, env) });
  } catch (error) {
    if (error.message === 'license_invalid') return json({ error: 'license_invalid' }, 403);
    return json({ error: 'verification_unavailable' }, 503);
  }
}
export function checkoutURL(plan, env) {
  if (env.DISTRIBUTION === 'free' || env.SALES_ENABLED !== 'true' || !['lifetime', 'annual'].includes(plan)) return null;
  const value = plan === 'lifetime' ? env.POLAR_LIFETIME_CHECKOUT_URL : env.POLAR_ANNUAL_CHECKOUT_URL;
  try { const url = new URL(value); return url.protocol === 'https:' && checkoutHosts.has(url.hostname) && !url.username && !url.password ? url.href : null; } catch { return null; }
}
export function donationURL(env) {
  try { const url=new URL(env.DONATION_URL); return url.protocol==='https:' && url.hostname==='ko-fi.com' && !url.username && !url.password && !url.port && url.pathname!=='/' ? url.href : null; } catch { return null; }
}
export function publicConfiguration(env) {
  const free = env.DISTRIBUTION === 'free';
  return { name: 'Agent Sentinel', donation_url: donationURL(env), distribution: free ? 'free' : 'paid', lifetime_eur: free ? null : 15, annual_eur: free ? null : 5, trial_days: free ? 0 : 7, activation_limit: free ? null : 2,
    organization_id: env.POLAR_ORGANIZATION_ID || null, lifetime_benefit_id: env.POLAR_LIFETIME_BENEFIT_ID || null,
    annual_benefit_id: env.POLAR_ANNUAL_BENEFIT_ID || null, sales_enabled: Boolean(checkoutURL('lifetime', env) && checkoutURL('annual', env)),
    trial_available: !free && Boolean(env.DB && env.RECEIPT_PRIVATE_JWK), license_validation_available: Boolean(env.POLAR_ACCESS_TOKEN && env.RECEIPT_PRIVATE_JWK && env.POLAR_ORGANIZATION_ID && env.POLAR_LIFETIME_BENEFIT_ID && env.POLAR_ANNUAL_BENEFIT_ID), support_email: SUPPORT,
    latest_version: env.LATEST_VERSION || '1.0.0', update_url: 'https://github.com/BrunoBacelar/agent-sentinel-releases/releases/latest' };
}
// Durable counters are atomic across isolates; never retain raw IP addresses.
export async function rateLimit(request, input, env, now = Math.floor(Date.now() / 1000)) {
  if (!env.DB || !env.RECEIPT_PRIVATE_JWK) return json({ error: 'setup_pending' }, 503);
  const ip = request.headers.get('cf-connecting-ip');
  if (!ip) return json({ error: 'verification_unavailable' }, 503);
  const route = new URL(request.url).pathname;
  const signing = await crypto.subtle.importKey('raw', encoder.encode(env.RECEIPT_PRIVATE_JWK), {name:'HMAC',hash:'SHA-256'}, false, ['sign']);
  const digest = async value => base64url(await crypto.subtle.sign('HMAC', signing, encoder.encode(value)));
  const bucket = Math.floor(now / 60), end = (bucket + 1) * 60;
  const budgets = [
    {key: await digest(route + ':ip:' + ip + ':' + bucket), limit: route === '/api/trial' ? 10 : 30},
    {key: await digest(route + ':device:' + input.installation_id + ':' + bucket), limit: 6}
  ];
  // The migration is idempotent for compatibility with the old hosted DB.
  await env.DB.prepare('CREATE TABLE IF NOT EXISTS rate_limits (key TEXT PRIMARY KEY, count INTEGER NOT NULL, expires_at INTEGER NOT NULL)').run();
  for (const budget of budgets) {
    const row = await env.DB.prepare('INSERT INTO rate_limits (key,count,expires_at) VALUES (?,1,?) ON CONFLICT(key) DO UPDATE SET count=count+1 WHERE count < ? RETURNING count').bind(budget.key,end,budget.limit).first();
    if (!row) {
      const response = json({error:'rate_limited'},429);
      response.headers.set('retry-after', String(Math.max(1,end-now)));
      return response;
    }
  }
  await env.DB.prepare('DELETE FROM rate_limits WHERE expires_at < ?').bind(now - 60).run();
  return null;
}
export async function api(request, env, fetcher) {
  const path = new URL(request.url).pathname;
  if (path === '/api/config' && request.method === 'GET') return json(publicConfiguration(env));
  if (path === '/api/health' && request.method === 'GET') { const c=publicConfiguration(env), ready=c.distribution==='free' || (c.trial_available && c.license_validation_available); return json({status:ready?'ok':'degraded',sales_enabled:c.sales_enabled,trial_available:c.trial_available,license_validation_available:c.license_validation_available},ready?200:503); }
  if (!['/api/trial', '/api/license/receipt'].includes(path)) return json({ error: 'not_found' }, 404);
  if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (path === '/api/trial' && env.DISTRIBUTION === 'free') return json({error:'trial_retired',free_version:'1.0.3',update_url:publicConfiguration(env).update_url},410);
  let input;
  try { input = await readInput(request); } catch { return json({ error: 'invalid_request' }, 400); }
  try {
    const limited = await rateLimit(request, input, env);
    if (limited) return limited;
    return await (path === '/api/trial' ? trialReceipt(input, env) : paidReceipt(input, env, fetcher));
  }
  catch { return json({ error: 'verification_unavailable' }, 503); }
}
