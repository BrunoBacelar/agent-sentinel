const origin = 'https://agent-sentinel-app.pages.dev';
const upstream = 'https://ee95b8ed-f6c6-4b49-b5f5-8c503a075645.search.ai.cloudflare.com/search';
const documents = /* SEARCH_DOCUMENTS */ [];
const headers = {'Content-Type':'text/markdown; charset=utf-8','Access-Control-Allow-Origin':'*','X-Content-Type-Options':'nosniff'};
const usage = '# Agent Sentinel search\n\nSearch the public product pages in Portuguese, English and Spanish.\n\nGET `/.well-known/search?q=your+question` or HTTP QUERY with a plain-text body or JSON `{ "q": "your question" }`. Results contain source URLs and published content, without generated answers.\n\nSee /agent-search.md and /llms.txt.\n';
const normalize = value => value.normalize('NFD').replace(/\p{M}/gu,'').toLowerCase();
export function localSearch(query, sources = documents) {
  const terms = [...new Set(normalize(query).match(/[\p{L}\p{N}]{3,}/gu) || [])];
  return sources.map(doc => ({...doc, score: terms.reduce((score, term) => score + (normalize(doc.text).includes(term) ? 1 : 0) + (normalize(doc.title).includes(term) ? 2 : 0), 0)}))
    .filter(doc => doc.score > 0).sort((a,b) => b.score-a.score).slice(0,5);
}
function markdown(results) {
  if (!results.length) return '# Agent Sentinel search\n\nNo matching pages. See [product facts]('+origin+'/en/facts/) or [all product information]('+origin+'/llms.txt).\n';
  return '# Agent Sentinel search results\n\n'+results.map(doc => '## '+doc.title.replace(/[\r\n]/g,' ')+'\n\nSource: '+doc.url+'\n\n'+doc.text).join('\n\n---\n\n')+'\n';
}
async function readQuery(request, url) {
  if (request.method === 'GET' || request.method === 'HEAD') return url.searchParams.get('q') || '';
  const reader = request.body?.getReader(); let bytes = 0, body = '';
  if (reader) {
    const decoder = new TextDecoder();
    for (;;) {
      const {done,value} = await reader.read(); if (done) break;
      bytes += value.byteLength;
      if (bytes > 2048) { await reader.cancel(); throw new RangeError('Request too large'); }
      body += decoder.decode(value,{stream:true});
    }
    body += decoder.decode();
  }
  if ((request.headers.get('Content-Type') || '').includes('application/json')) {
    const parsed = JSON.parse(body); return parsed.q;
  }
  return body;
}
export default {
  async fetch(request, env, context) {
    const url = new URL(request.url);
    if (url.pathname !== '/.well-known/search') return env.ASSETS.fetch(request);
    if (request.method === 'OPTIONS') return new Response(null,{status:204,headers:{...headers,'Access-Control-Allow-Methods':'GET, HEAD, QUERY, POST, OPTIONS','Access-Control-Allow-Headers':'Content-Type'}});
    if (!['GET','HEAD','QUERY','POST'].includes(request.method)) return new Response('Method not allowed',{status:405,headers:{...headers,Allow:'GET, HEAD, QUERY, POST, OPTIONS'}});
    let query;
    try { query = await readQuery(request,url); }
    catch (error) { return new Response(error instanceof RangeError ? 'Request too large' : 'Invalid query',{status:error instanceof RangeError ? 413 : 400,headers}); }
    if (typeof query !== 'string' || query.length > 512) return new Response('Query must be a string of at most 512 characters',{status:400,headers});
    query = query.replace(/\s+/g,' ').trim();
    if (!query) return new Response(request.method === 'HEAD' ? null : usage,{headers:{...headers,'Cache-Control':'public, max-age=300'}});
    if (request.method === 'HEAD') return new Response(null,{headers});
    const key = new Request(origin+'/.well-known/search?q='+encodeURIComponent(query));
    const cache = globalThis.caches?.default;
    const cached = await cache?.match(key);
    if (cached) return request.method === 'HEAD' ? new Response(null,{headers:cached.headers}) : cached;
    let results, source = 'site-index';
    try {
      const response = await fetch(upstream,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({messages:[{role:'user',content:query}]}),signal:AbortSignal.timeout(5000)});
      if (response.ok) {
        const data = await response.json();
        results = data.result?.chunks?.filter(chunk => {
          try { return new URL(chunk.item?.key).origin === origin && typeof chunk.text === 'string'; } catch { return false; }
        }).slice(0,5).map(chunk => ({url:chunk.item.key,title:chunk.item.metadata?.title || 'Agent Sentinel',text:chunk.text.slice(0,16000)}));
        if (results?.length) source = 'cloudflare-ai-search';
      }
    } catch { /* Keep public facts searchable when the upstream is unavailable or limited. */ }
    if (!results?.length) results = localSearch(query);
    const response = new Response(markdown(results),{headers:{...headers,'Cache-Control':'public, max-age='+(source === 'cloudflare-ai-search' ? '3600' : '300'),'X-Agent-Search-Source':source}});
    if (cache && context?.waitUntil) context.waitUntil(cache.put(key,response.clone()));
    return request.method === 'HEAD' ? new Response(null,{headers:response.headers}) : response;
  }
};
