// Native Worker staging slice. No Node server, origin proxy, or native dependencies.
const COOKIE = '__Host-strawlabs_edge';
const TTL = 86400;
const hex = bytes => [...new Uint8Array(bytes)].map(x => x.toString(16).padStart(2,'0')).join('');
const token = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const hash = async s => hex(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(s)));
const validToken = s => typeof s === 'string' && /^[a-f0-9]{64}$/.test(s);
function json(data,status=200,headers={}) {
  return Response.json(data,{status,headers:{'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer',...headers}});
}
class HttpError extends Error { constructor(status,code,message){super(message);this.status=status;this.code=code;} }
const fail = (status,code,message) => {throw new HttpError(status,code,message);};
// Report only names and validation states; never include credential values.
function configIssues(env){
  const rules={
    SUPABASE_URL:/^https:\/\/[a-z0-9-]+\.supabase\.co\/?$/,
    SUPABASE_SECRET_KEY:/^sb_secret_[A-Za-z0-9_-]+$/,
    SUPABASE_PUBLISHABLE_KEY:/^sb_publishable_[A-Za-z0-9_-]+$/
  };
  const issues={};
  for(const [name,rule] of Object.entries(rules)){
    const value=env[name];
    if(value===undefined||value===null||value==='')issues[name]='MISSING';
    else if(typeof value!=='string'||!rule.test(value))issues[name]='INVALID_FORMAT';
    else if(value!==value.trim())issues[name]='INVALID_FORMAT';
  }
  return issues;
}
function config(env){
  if(Object.keys(configIssues(env)).length)fail(503,'NOT_CONFIGURED','Staging backend is not configured.');
  return env.SUPABASE_URL.replace(/\/$/,'');
}
// Explicit manual redirect mode works on older Workers compatibility dates.
// Do not follow redirects with privileged API keys or login credentials.
async function supabaseFetch(url,init){
  let res;
  try{
    res=await fetch(url,{...init,redirect:'manual',headers:{...init.headers,'User-Agent':'StrawLabs-Backend/1.0'}});
  }catch{
    fail(503,'UPSTREAM_CONNECTION_FAILED','Supabase connection unavailable.');
  }
  if(res.status>=300&&res.status<400)fail(503,'UPSTREAM_REDIRECT_BLOCKED','Unexpected upstream redirect blocked.');
  return res;
}
async function upstreamJson(res){
  try{return await res.json();}catch{fail(503,'UPSTREAM_INVALID_RESPONSE','Unexpected upstream response.');}
}
async function rpc(env,name,args={}){
  const res=await supabaseFetch(config(env)+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:env.SUPABASE_SECRET_KEY,'Content-Profile':'strawlabs_edge','Accept-Profile':'strawlabs_edge','Content-Type':'application/json'},body:JSON.stringify(args)});
  if(!res.ok) fail(503,'DATABASE_UNAVAILABLE','Database operation unavailable.');
  return upstreamJson(res);
}
function cookie(req){const matches=(req.headers.get('Cookie')||'').split(';').map(x=>x.trim()).filter(x=>x.startsWith(COOKIE+'=')); if(matches.length!==1)return null; const v=matches[0].slice(COOKIE.length+1);return validToken(v)?v:null;}
async function session(req,env){const raw=cookie(req); if(!raw)fail(401,'UNAUTHORIZED','Valid authenticated session required');const s=await rpc(env,'session_get',{p_hash:await hash(raw)});if(!s)fail(401,'UNAUTHORIZED','Valid authenticated session required');return s;}
async function body(req){
  if(!/^application\/json(?:\s*;|$)/i.test(req.headers.get('Content-Type')||''))fail(415,'INVALID_CONTENT_TYPE','Expected JSON');
  const reader=req.body?.getReader();if(!reader)fail(400,'VALIDATION_ERROR','Missing body');let total=0;const chunks=[];
  try{for(;;){const {done,value}=await reader.read();if(done)break;total+=value.byteLength;if(total>4096){await reader.cancel();fail(413,'BODY_TOO_LARGE','Request too large');}chunks.push(value);}}finally{reader.releaseLock();}
  const bytes=new Uint8Array(total);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.byteLength;}
  try{const obj=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));if(!obj||Array.isArray(obj)||typeof obj!=='object')throw Error();return obj;}catch{fail(400,'VALIDATION_ERROR','Invalid JSON');}
}
function origin(req){if(req.headers.get('Origin')!==new URL(req.url).origin)fail(403,'CSRF_ORIGIN_MISMATCH','Origin validation failed');}
function secureEq(a,b){if(!validToken(a)||!validToken(b))return false;let n=0;for(let i=0;i<64;i++)n|=a.charCodeAt(i)^b.charCodeAt(i);return n===0;}
async function login(req,env){
  origin(req);const b=await body(req);const identifier=typeof b.identifier==='string'?b.identifier.trim():'';const password=b.password;
  if(identifier.length<3||identifier.length>254||typeof password!=='string'||!password.length||password.length>128)fail(400,'VALIDATION_ERROR','Invalid input');
  const ip=req.headers.get('CF-Connecting-IP');if(!ip||ip.length>64)fail(400,'INVALID_CLIENT','Invalid client address');
  const limit=await rpc(env,'login_limit',{p_ip:await hash('ip:'+ip),p_identifier:await hash('id:'+identifier.toLowerCase())});
  if(limit!==true)fail(429,'RATE_LIMITED','Too many login attempts. Try again later.');
  const target=await rpc(env,'login_target',{p_identifier:identifier});
  if(!target)fail(401,'UNAUTHORIZED','Invalid credentials');
  const res=await supabaseFetch(config(env)+'/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:env.SUPABASE_PUBLISHABLE_KEY,'Content-Type':'application/json'},body:JSON.stringify({email:target.email,password})});
  if(res.status===429)fail(429,'RATE_LIMITED','Too many login attempts. Try again later.');
  if(res.status>=500)fail(503,'AUTH_UNAVAILABLE','Authentication temporarily unavailable.');
  if(!res.ok)fail(401,'UNAUTHORIZED','Invalid credentials');
  const auth=await upstreamJson(res);
  if(auth.user?.id!==target.authId||!auth.user?.email_confirmed_at)fail(401,'UNAUTHORIZED','Invalid credentials');
  const raw=token(),csrf=token();
  const s=await rpc(env,'session_create',{p_auth_id:target.authId,p_hash:await hash(raw),p_csrf:csrf});
  if(!s)fail(401,'UNAUTHORIZED','Invalid credentials');
  return json(s,200,{'Set-Cookie':`${COOKIE}=${raw}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${TTL}`});
}
async function handle(req,env){
  const url=new URL(req.url),p=url.pathname,m=req.method;
  if(p!=='/api'&&!p.startsWith('/api/'))return env.ASSETS.fetch(req);
  if(m==='GET'&&p==='/api/v1/health'){
    const issues=configIssues(env);
    if(Object.keys(issues).length)return json({error:{code:'NOT_CONFIGURED',message:'Staging backend is not configured.',configuration:issues,diagnosticVersion:1}},503);
    const h=await rpc(env,'health');if(h?.status!=='ok')fail(503,'DATABASE_UNAVAILABLE','Database not initialized');return json({status:'ok',service:'strawlabs-edge-staging',stage:1});
  }
  if(m==='GET'&&p==='/api/v1/settings/public')return json(await rpc(env,'public_settings'));
  if(m==='GET'&&p==='/api/v1/public/overview')return json(await rpc(env,'public_overview'));
  if(m==='GET'&&/^\/api\/v1\/pages\/[a-z0-9-]{2,64}$/.test(p)){const page=await rpc(env,'public_page',{p_slug:p.split('/').pop()});if(!page)fail(404,'NOT_FOUND','Page not found');return json(page);}
  if(m==='POST'&&p==='/api/v1/auth/login')return login(req,env);
  if(m==='GET'&&p==='/api/v1/auth/me')return json(await session(req,env));
  if(m==='POST'&&p==='/api/v1/auth/logout'){
    origin(req);const s=await session(req,env);if(!secureEq(req.headers.get('X-CSRF-Token'),s.csrfToken))fail(403,'CSRF_INVALID','Invalid or missing CSRF token');
    await rpc(env,'session_revoke',{p_hash:await hash(cookie(req))});return json({loggedOut:true},200,{'Set-Cookie':`${COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0`});
  }
  if(m==='GET'&&p==='/api/v1/dashboard/summary'){const raw=cookie(req);if(!raw)fail(401,'UNAUTHORIZED','Valid authenticated session required');const d=await rpc(env,'dashboard',{p_hash:await hash(raw)});if(!d)fail(401,'UNAUTHORIZED','Dashboard unavailable');return json(d);}
  if(m==='GET'&&p==='/api/v1/admin/ping'){const s=await session(req,env);if(!s.user.permissions.includes('audit:logs:read'))fail(403,'FORBIDDEN','Insufficient permissions');return json({authorized:true,userId:s.user.id,roles:s.user.roles});}
  // Unmigrated routes are deliberately unavailable, not fake successful responses.
  fail(503,'STAGING_NOT_MIGRATED','This feature is not available in the staging migration yet.');
}
export default {async fetch(req,env){try{return await handle(req,env);}catch(e){if(e instanceof HttpError)return json({error:{code:e.code,message:e.message}},e.status);return json({error:{code:'SERVICE_UNAVAILABLE',message:'Staging backend temporarily unavailable.'}},503);}}};
