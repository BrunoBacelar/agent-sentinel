import { api, checkoutURL, publicConfiguration } from './service.js';
export function safeDownload(env) {
  try { const url = new URL(env.DOWNLOAD_URL); return url.protocol === 'https:' && url.hostname === 'github.com' && url.pathname.startsWith('/BrunoBacelar/agent-sentinel-releases/releases/download/') ? url.href : null; } catch { return null; }
}
export function publicWebsiteURL(env) {
  try {
    const url = new URL(env.PUBLIC_WEBSITE_URL);
    return url.protocol === 'https:' && url.hostname === 'agent-sentinel-app.pages.dev' && !url.username && !url.password ? url.origin + '/' : null;
  } catch { return null; }
}
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname.startsWith('/api/')) return api(request, env);
    if (!['GET','HEAD'].includes(request.method)) return new Response('Method not allowed', { status: 405 });
    if (url.pathname === '/') {
      const target = publicWebsiteURL(env);
      if (target) return Response.redirect(target, 301);
    }
    if (url.pathname.startsWith('/checkout/')) {
      const target = checkoutURL(url.pathname.slice(10), env);
      return target ? Response.redirect(target, 303) : new Response('As compras não estão disponíveis. Visita https://agent-sentinel-app.pages.dev/ para descarregar a versão gratuita.', { status: 503, headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' } });
    }
    if (url.pathname === '/download') { const target = safeDownload(env); return target ? Response.redirect(target, 303) : new Response('O instalador ainda não está disponível. Volta em breve.', { status: 503 }); }
    if (url.pathname === '/icon.png') return new Response(Uint8Array.from(atob(ICON_BASE64), c => c.charCodeAt(0)), { headers: { 'content-type': 'image/png', 'cache-control': 'public,max-age=3600' } });
    if (url.pathname === '/robots.txt') return new Response('User-agent: *\nDisallow: /api/\nDisallow: /checkout/\n');
    if (url.pathname !== '/') return new Response('Not found', { status: 404 });
    return new Response('Agent Sentinel: visit https://agent-sentinel-app.pages.dev/', { headers: {'content-type':'text/plain; charset=utf-8'} });
  }
};
