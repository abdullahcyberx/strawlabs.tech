import {test} from 'node:test';
import assert from 'node:assert/strict';
import worker from './worker.mjs';
const env={SUPABASE_URL:'https://test.supabase.co',SUPABASE_SECRET_KEY:'sb_secret_mock',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_mock',ASSETS:{fetch:()=>new Response('original UI')}};
const origin='https://strawlabs-edge-staging.example';
const request=(p,init)=>new Request(origin+p,init);
const login=(other={})=>request('/api/v1/auth/login',{method:'POST',headers:{Origin:origin,'Content-Type':'application/json','CF-Connecting-IP':'192.0.2.1',...other},body:JSON.stringify({identifier:'edge_test',password:'test-password-only'})});
const sessionData={user:{id:'test',roles:['PARTICIPANT'],permissions:[]},csrfToken:'a'.repeat(64)};
async function mocked(handler,fn){const prior=globalThis.fetch;globalThis.fetch=handler;try{await fn();}finally{globalThis.fetch=prior;}}
test('serves original assets, no origin required',async()=>assert.equal(await (await worker.fetch(request('/'),env)).text(),'original UI'));
test('configuration missing fails closed',async()=>assert.equal((await worker.fetch(request('/api/v1/health'),{})).status,503));
test('unmigrated writes and reads fail explicitly',async()=>{for(const p of ['/api/v1/auth/register','/api/v1/competitions','/api/v1/admin/users'])assert.equal((await worker.fetch(request(p),env)).status,503);});
test('cross-origin login rejected before upstream',async()=>{await mocked(()=>{throw Error('unexpected network');},async()=>assert.equal((await worker.fetch(login({Origin:'https://evil.example'}),env)).status,403));});
test('missing session cannot access admin',async()=>assert.equal((await worker.fetch(request('/api/v1/admin/ping'),env)).status,401));
test('database rate limit prevents password request',async()=>{let n=0;await mocked(async url=>{n++;assert.ok(url.endsWith('/login_limit'));return Response.json(false);},async()=>assert.equal((await worker.fetch(login(),env)).status,429));assert.equal(n,1);});
test('login verifies Supabase user identity and stores only hash in database',async()=>{let hash;await mocked(async(url,init)=>{const b=JSON.parse(init.body);if(url.endsWith('/login_limit'))return Response.json(true);if(url.endsWith('/login_target'))return Response.json({email:'test@example.invalid',authId:'uuid'});if(url.includes('/auth/v1/token')){assert.equal(init.headers.apikey,env.SUPABASE_PUBLISHABLE_KEY);return Response.json({user:{id:'uuid',email_confirmed_at:'now'},access_token:'not-returned'});}if(url.endsWith('/session_create')){assert.equal(init.headers.apikey,env.SUPABASE_SECRET_KEY);assert.equal(init.headers['Content-Profile'],'strawlabs_edge');assert.equal(b.p_auth_id,'uuid');assert.match(b.p_hash,/^[a-f0-9]{64}$/);hash=b.p_hash;return Response.json(sessionData);}throw Error('unexpected network');},async()=>{const r=await worker.fetch(login(),env);assert.equal(r.status,200);const c=r.headers.get('Set-Cookie');assert.match(c,/Secure; HttpOnly; SameSite=Lax/);const raw=c.split('=')[1].split(';')[0];assert.notEqual(raw,hash);assert.equal(Buffer.from(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(raw))).toString('hex'),hash);assert.equal((await r.text()).includes('not-returned'),false);});});
test('mismatched Supabase identity is refused',async()=>{await mocked(async url=>{if(url.endsWith('/login_limit'))return Response.json(true);if(url.endsWith('/login_target'))return Response.json({email:'test@example.invalid',authId:'expected'});if(url.includes('/auth/v1/token'))return Response.json({user:{id:'different',email_confirmed_at:'now'}});throw Error('unexpected network');},async()=>assert.equal((await worker.fetch(login(),env)).status,401));});
test('participant cannot access admin and missing CSRF cannot log out',async()=>{const headers={Cookie:'__Host-strawlabs_edge='+'b'.repeat(64),Origin:origin};await mocked(async url=>{assert.ok(url.endsWith('/session_get'));return Response.json(sessionData);},async()=>{assert.equal((await worker.fetch(request('/api/v1/admin/ping',{headers}),env)).status,403);assert.equal((await worker.fetch(request('/api/v1/auth/logout',{method:'POST',headers}),env)).status,403);});});
test('valid logout revokes server-side session and clears cookie',async()=>{let revoked=false;await mocked(async url=>{if(url.endsWith('/session_get'))return Response.json(sessionData);assert.ok(url.endsWith('/session_revoke'));revoked=true;return Response.json(true);},async()=>{const r=await worker.fetch(request('/api/v1/auth/logout',{method:'POST',headers:{Cookie:'__Host-strawlabs_edge='+'b'.repeat(64),Origin:origin,'X-CSRF-Token':'a'.repeat(64)}}),env);assert.equal(r.status,200);assert.match(r.headers.get('Set-Cookie'),/Max-Age=0/);});assert.equal(revoked,true);});
test('upstream errors do not disclose secrets or SQL details',async()=>{await mocked(async()=>new Response('secret and SQL',{status:500}),async()=>{const r=await worker.fetch(request('/api/v1/health'),env);assert.equal(r.status,503);assert.equal((await r.text()).includes('secret and SQL'),false);});});

test('health configuration diagnostic distinguishes missing and invalid without disclosing values',async()=>{
  await mocked(()=>{throw Error('unexpected network');},async()=>{
    const r=await worker.fetch(request('/api/v1/health'),{SUPABASE_URL:'invalid-private-url',SUPABASE_SECRET_KEY:'wrong-secret-value',ASSETS:env.ASSETS});
    assert.equal(r.status,503);const text=await r.text();const result=JSON.parse(text);
    assert.deepEqual(result.error.configuration,{SUPABASE_URL:'INVALID_FORMAT',SUPABASE_SECRET_KEY:'INVALID_FORMAT',SUPABASE_PUBLISHABLE_KEY:'MISSING'});
    assert.equal(result.error.diagnosticVersion,1);assert.equal(text.includes('wrong-secret-value'),false);assert.equal(text.includes('invalid-private-url'),false);
  });
});
test('valid configuration still reaches health RPC',async()=>{
  await mocked(async url=>{assert.equal(url,'https://test.supabase.co/rest/v1/rpc/health');return Response.json({status:'ok'});},async()=>{
    const r=await worker.fetch(request('/api/v1/health'),env);assert.equal(r.status,200);assert.equal((await r.json()).status,'ok');
  });
});


test('health uses server User-Agent and compatible manual redirect mode',async()=>{
  await mocked(async(url,init)=>{assert.equal(init.redirect,'manual');assert.equal(init.headers['User-Agent'],'StrawLabs-Backend/1.0');assert.equal(init.headers.apikey,env.SUPABASE_SECRET_KEY);return Response.json({status:'ok'});},async()=>assert.equal((await worker.fetch(request('/api/v1/health'),env)).status,200));
});
test('redirects with credentials are blocked and never followed',async()=>{
  let calls=0;await mocked(async(url,init)=>{calls++;assert.equal(init.redirect,'manual');return new Response(null,{status:302,headers:{Location:'https://untrusted.example/'}});},async()=>{const r=await worker.fetch(request('/api/v1/health'),env);assert.equal(r.status,503);assert.equal((await r.json()).error.code,'UPSTREAM_REDIRECT_BLOCKED');});assert.equal(calls,1);
});
test('network exceptions are safely classified without leaking details',async()=>{
  await mocked(async()=>{throw new Error('secret transport details');},async()=>{const r=await worker.fetch(request('/api/v1/health'),env);assert.equal(r.status,503);const t=await r.text();assert.equal(JSON.parse(t).error.code,'UPSTREAM_CONNECTION_FAILED');assert.equal(t.includes('secret transport details'),false);});
});
test('invalid upstream JSON is safely classified',async()=>{
  await mocked(async()=>new Response('private upstream data'),async()=>{const r=await worker.fetch(request('/api/v1/health'),env);assert.equal(r.status,503);const t=await r.text();assert.equal(JSON.parse(t).error.code,'UPSTREAM_INVALID_RESPONSE');assert.equal(t.includes('private upstream data'),false);});
});
test('authentication exchange also blocks redirects with server User-Agent',async()=>{
  let calls=0;await mocked(async(url,init)=>{calls++;assert.equal(init.redirect,'manual');assert.equal(init.headers['User-Agent'],'StrawLabs-Backend/1.0');if(url.endsWith('/login_limit'))return Response.json(true);if(url.endsWith('/login_target'))return Response.json({email:'test@example.invalid',authId:'uuid'});assert.ok(url.includes('/auth/v1/token'));return new Response(null,{status:307,headers:{Location:'https://untrusted.example/'}});},async()=>{const r=await worker.fetch(login(),env);assert.equal(r.status,503);assert.equal((await r.json()).error.code,'UPSTREAM_REDIRECT_BLOCKED');});assert.equal(calls,3);
});

test('practice catalog filters and pagination go to bounded SQL RPC',async()=>{await mocked(async(url,init)=>{assert.ok(url.endsWith('/practice_list'));const b=JSON.parse(init.body);assert.equal(b.p_page,2);assert.equal(b.p_limit,20);assert.equal(b.p_search,'test');assert.equal(b.p_hash,null);return Response.json({challenges:[],pagination:{page:2}});},async()=>{assert.equal((await worker.fetch(request('/api/v1/challenges?search=test&page=2'),env)).status,200);assert.equal((await worker.fetch(request('/api/v1/challenges?limit=1000'),env)).status,400);assert.equal((await worker.fetch(request('/api/v1/challenges?competitionSlug=secret'),env)).status,503);});});
const sub=(headers={},flag='STRAW{TEST}')=>request('/api/v1/challenges/test/submit',{method:'POST',headers:{Origin:origin,'Content-Type':'application/json',Cookie:'__Host-strawlabs_edge='+'b'.repeat(64),'X-CSRF-Token':'a'.repeat(64),...headers},body:JSON.stringify({flag})});
test('flag submissions enforce origin and csrf format before any upstream request',async()=>await mocked(()=>{throw Error('unexpected network');},async()=>{assert.equal((await worker.fetch(sub({Origin:'https://evil.example'}),env)).status,403);assert.equal((await worker.fetch(sub({'X-CSRF-Token':''}),env)).status,403);assert.equal((await worker.fetch(sub({Cookie:''}),env)).status,401);assert.equal((await worker.fetch(sub(),env)).status,503);}));
test('flag HMAC is compatible with Node and no plaintext flag is forwarded',async()=>{const {createHmac}=await import('node:crypto');const pepper='f'.repeat(64);await mocked(async(url,init)=>{assert.ok(url.endsWith('/practice_submit'));const b=JSON.parse(init.body);assert.equal(b.p_exact,createHmac('sha256',pepper).update('STRAW{TEST}').digest('hex'));assert.equal(b.p_folded,createHmac('sha256',pepper).update('straw{test}').digest('hex'));assert.equal(b.p_csrf,'a'.repeat(64));assert.equal(b.p_target,'test');assert.ok(!init.body.includes('STRAW{TEST}'));return Response.json({correct:true,pointsAwarded:100});},async()=>{assert.equal((await worker.fetch(sub(),{...env,FLAG_HMAC_PEPPER:pepper})).status,200);});});
test('database authorization and duplicate errors preserve HTTP status',async()=>await mocked(async()=>Response.json({httpStatus:409,error:{code:'ALREADY_SOLVED',message:'Already solved'}}),async()=>{const r=await worker.fetch(sub(),{...env,FLAG_HMAC_PEPPER:'f'.repeat(64)});assert.equal(r.status,409);assert.equal((await r.json()).error.code,'ALREADY_SOLVED');}));
test('unsupported team and competition endpoints do not fake results',async()=>await mocked(()=>{throw Error('unexpected network');},async()=>{assert.equal((await worker.fetch(request('/api/v1/leaderboards/global?type=TEAM'),env)).status,503);assert.equal((await worker.fetch(request('/api/v1/leaderboards/competitions/test'),env)).status,503);}));
test('detail never returns empty hints for an unavailable challenge',async()=>await mocked(async()=>Response.json({httpStatus:404,error:{code:'NOT_FOUND',message:'Challenge not found'}}),async()=>{assert.equal((await worker.fetch(request('/api/v1/challenges/hidden/hints'),env)).status,404);}));
