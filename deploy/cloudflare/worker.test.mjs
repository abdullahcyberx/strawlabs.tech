import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './worker.mjs';
const secret = 'a'.repeat(64);
const env = { ORIGIN_PROXY_SECRET: secret, ASSETS: { fetch: async () => new Response('real asset') } };
const request = (path, init = {}) => new Request('https://strawlabs.tech'+path, { ...init, headers: { 'CF-Connecting-IP': '203.0.113.10', ...(init.headers || {}) } });
test('static assets delegated to Cloudflare', async () => {
  assert.equal(await (await worker.fetch(request('/'),env)).text(),'real asset');
});
test('fail closed when secret missing and block preview API', async () => {
  assert.equal((await worker.fetch(request('/api/v1/health'),{})).status,503);
  assert.equal((await worker.fetch(new Request('https://test.workers.dev/api/v1/health'),env)).status,403);
});
test('proxy keeps auth, overwrites spoofed headers, preserves cookies and disables cache', async t => {
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    assert.equal(url, 'https://origin.strawlabs.tech/api/v1/auth/login?x=1');
    assert.equal(init.headers.get('X-Strawlabs-Origin-Secret'),secret);
    assert.equal(init.headers.get('X-Strawlabs-Client-IP'),'203.0.113.10');
    assert.equal(init.headers.get('X-Forwarded-For'),null);
    assert.equal(init.headers.get('Origin'),'https://strawlabs.tech');
    assert.equal(init.headers.get('Cookie'),'strawlabs_sid=sample');
    assert.equal(init.headers.get('X-CSRF-Token'),'sample');
    assert.equal(await new Response(init.body).text(),'{}');
    const headers = new Headers({'Cache-Control':'public, max-age=3600'});
    headers.append('Set-Cookie','a=1; Secure'); headers.append('Set-Cookie','b=2; Secure');
    return new Response('ok',{headers});
  });
  const res = await worker.fetch(request('/api/v1/auth/login?x=1', {method:'POST',body:'{}',headers:{Origin:'https://strawlabs.tech',Cookie:'strawlabs_sid=sample','X-CSRF-Token':'sample','X-Strawlabs-Origin-Secret':'spoof','X-Strawlabs-Client-IP':'spoof','X-Forwarded-For':'spoof'}}),env);
  assert.equal(res.status,200);
  assert.equal(res.headers.get('Cache-Control'),'private, no-store');
  assert.equal(res.headers.getSetCookie().length,2);
});
test('reject redirects and return unavailable on upstream failure', async t => {
  const mock = t.mock.method(globalThis,'fetch',async()=>new Response(null,{status:302,headers:{Location:'https://example.com'}}));
  assert.equal((await worker.fetch(request('/api/v1/health'),env)).status,502);
  mock.mock.mockImplementation(async()=>{throw new Error('offline')});
  assert.equal((await worker.fetch(request('/api/v1/health'),env)).status,503);
});
test('hosted backend is configurable without changing the public domain', async t => {
  t.mock.method(globalThis,'fetch',async(url,init)=>{
    assert.equal(url,'https://example-container.example/api/v1/health');
    assert.equal(init.headers.get('X-Strawlabs-Origin-Secret'),secret);
    return new Response('healthy');
  });
  assert.equal(await (await worker.fetch(request('/api/v1/health'),{...env,BACKEND_ORIGIN:'https://example-container.example'})).text(),'healthy');
});
test('invalid or recursive origin fails closed',async()=>{
  for(const BACKEND_ORIGIN of ['http://example.com','https://strawlabs.tech','https://user:pass@example.com','https://example.com/path']) {
    assert.equal((await worker.fetch(request('/api/v1/health'),{...env,BACKEND_ORIGIN})).status,503);
  }
});
