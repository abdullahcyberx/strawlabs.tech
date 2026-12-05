// Real React assets on Workers; existing Node API remains on a private loopback
// listener published via Cloudflare Tunnel. This is not a Fastify runtime port.
const DEFAULT_ORIGIN = 'https://origin.strawlabs.tech';
const PUBLIC_HOST = 'strawlabs.tech';
const hopHeaders = [
  'connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization',
  'te', 'trailer', 'transfer-encoding', 'upgrade', 'host', 'content-length',
  'forwarded', 'x-real-ip', 'x-strawlabs-origin-secret', 'x-strawlabs-client-ip',
];
function error(status, code, message) {
  return Response.json({ error: { code, message } }, {
    status, headers: { 'Cache-Control': 'no-store' },
  });
}
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const isApi = url.pathname === '/api' || url.pathname.startsWith('/api/');
    if (!isApi) {
      if (url.hostname === 'api.strawlabs.tech') {
        return error(404, 'NOT_FOUND', 'API route not found.');
      }
      return env.ASSETS.fetch(request);
    }
    // Only the canonical site and its API alias may access the origin.
    if (url.hostname !== PUBLIC_HOST && url.hostname !== 'api.strawlabs.tech') {
      return error(403, 'HOST_NOT_ALLOWED', 'Use https://strawlabs.tech.');
    }
    const secret = env.ORIGIN_PROXY_SECRET;
    if (typeof secret !== 'string' || !/^[0-9a-f]{64}$/i.test(secret)) {
      return error(503, 'ORIGIN_NOT_CONFIGURED', 'Backend is not configured.');
    }
    let origin;
    try {
      origin = new URL(env.BACKEND_ORIGIN || DEFAULT_ORIGIN);
      if (origin.protocol !== 'https:' || origin.username || origin.password || origin.pathname !== '/' || origin.search || origin.hash || [PUBLIC_HOST, 'api.strawlabs.tech'].includes(origin.hostname)) throw new Error('Invalid origin');
    } catch {
      return error(503, 'ORIGIN_NOT_CONFIGURED', 'Backend origin is invalid.');
    }
    const clientIp = request.headers.get('CF-Connecting-IP');
    if (!clientIp) return error(400, 'CLIENT_IP_MISSING', 'Invalid request.');
    const headers = new Headers(request.headers);
    // Preserve the browser Origin, cookie, CSRF token and content type.
    for (const name of (headers.get('connection') || '').split(',')) {
      if (name.trim()) headers.delete(name.trim());
    }
    for (const name of [...headers.keys()]) {
      if (name.startsWith('cf-') || name.startsWith('x-forwarded-')) headers.delete(name);
    }
    for (const name of hopHeaders) headers.delete(name);
    headers.set('X-Strawlabs-Origin-Secret', secret);
    headers.set('X-Strawlabs-Client-IP', clientIp);
    try {
      const upstream = await fetch(origin.origin + url.pathname + url.search, {
        method: request.method, headers,
        body: request.method === 'GET' || request.method === 'HEAD' ? undefined : request.body,
        redirect: 'manual',
        cf: { cacheEverything: false, cacheTtl: 0 },
      });
      // Do not follow a redirect with an internal credential or disclose it.
      if (upstream.status >= 300 && upstream.status < 400 && upstream.status !== 304) {
        return error(502, 'ORIGIN_REDIRECT', 'Unexpected backend redirect.');
      }
      const response = new Response(upstream.body, upstream);
      response.headers.set('Cache-Control', 'private, no-store');
      response.headers.delete('CDN-Cache-Control');
      response.headers.delete('Cloudflare-CDN-Cache-Control');
      return response;
    } catch {
      return error(503, 'BACKEND_UNAVAILABLE', 'The backend is temporarily unavailable.');
    }
  },
};
