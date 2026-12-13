// Native Worker staging slice. No Node server, origin proxy, or native dependencies.
const COOKIE = '__Host-strawlabs_edge';
const TTL = 86400;
const hex = bytes => [...new Uint8Array(bytes)].map(x => x.toString(16).padStart(2,'0')).join('');
const token = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const hash = async s => hex(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(s)));
const validToken = s => typeof s === 'string' && /^[a-f0-9]{64}$/.test(s);
const API_SECURITY = {
  'Cache-Control':'private, no-store',
  'X-Content-Type-Options':'nosniff',
  'Referrer-Policy':'no-referrer',
  'X-Frame-Options':'DENY',
  'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'; sandbox",
  'Cross-Origin-Resource-Policy':'same-origin',
  'Strict-Transport-Security':'max-age=31536000',
};
function json(data,status=200,headers={}) {
  return Response.json(data,{status,headers:{...API_SECURITY,...headers}});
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
async function readBounded(req,maxBytes){
  const declared=req.headers.get('Content-Length');if(declared&&(!/^\d+$/.test(declared)||Number(declared)>maxBytes))fail(413,'BODY_TOO_LARGE','Request too large');
  const reader=req.body?.getReader();if(!reader)fail(400,'VALIDATION_ERROR','Missing body');let total=0;const chunks=[];
  try{for(;;){const {done,value}=await reader.read();if(done)break;total+=value.byteLength;if(total>maxBytes){await reader.cancel();fail(413,'BODY_TOO_LARGE','Request too large');}chunks.push(value);}}finally{reader.releaseLock();}
  const bytes=new Uint8Array(total);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.byteLength;}return bytes;
}
async function body(req,maxBytes=4096){
  if(!/^application\/json(?:\s*;|$)/i.test(req.headers.get('Content-Type')||''))fail(415,'INVALID_CONTENT_TYPE','Expected JSON');
  const bytes=await readBounded(req,maxBytes);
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
  if(typeof target.credentialEpoch!=='string'||!/^\d{1,19}$/.test(target.credentialEpoch))fail(503,'AUTH_UNAVAILABLE','Authentication temporarily unavailable.');
  const res=await supabaseFetch(config(env)+'/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:env.SUPABASE_PUBLISHABLE_KEY,'Content-Type':'application/json'},body:JSON.stringify({email:target.email,password})});
  if(res.status===429)fail(429,'RATE_LIMITED','Too many login attempts. Try again later.');
  if(res.status>=500)fail(503,'AUTH_UNAVAILABLE','Authentication temporarily unavailable.');
  if(!res.ok)fail(401,'UNAUTHORIZED','Invalid credentials');
  const auth=await upstreamJson(res);
  if(auth.user?.id!==target.authId||!auth.user?.email_confirmed_at)fail(401,'UNAUTHORIZED','Invalid credentials');
  const raw=token(),csrf=token();
  const s=await rpc(env,'session_create_guarded',{p_auth_id:target.authId,p_hash:await hash(raw),p_csrf:csrf,p_epoch:target.credentialEpoch});
  if(!s)fail(401,'UNAUTHORIZED','Invalid credentials');
  return json(s,200,{'Set-Cookie':`${COOKIE}=${raw}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${TTL}`});
}
// Stage 2B: server-managed registration, intentionally no email ownership verification.
async function register(req,env){
  origin(req);const b=await body(req);
  const username=b.username,displayName=typeof b.displayName==='string'?b.displayName.trim():'',email=typeof b.email==='string'?b.email.trim().toLowerCase():'',password=b.password;
  const country=b.country===undefined?null:typeof b.country==='string'?b.country.trim().toUpperCase():'';
  const code=b.registrationCode===undefined?'':typeof b.registrationCode==='string'?b.registrationCode.trim():null;
  if(typeof username!=='string'||!(/^[a-zA-Z0-9_]{3,24}$/).test(username)||displayName.length<2||displayName.length>48||email.length>254||!(/^[^\s@]+@[^\s@]+\.[^\s@]+$/).test(email)||country!==null&&!(/^[A-Z]{2}$/).test(country)||code===null||code.length>64)fail(400,'VALIDATION_ERROR','Invalid registration details. Check your username, display name, email and country.');
  if(typeof password!=='string'||Array.from(password).length<8||new TextEncoder().encode(password).length>72)fail(400,'VALIDATION_ERROR','Choose a password with at least 8 characters and at most 72 UTF-8 bytes.');
  const ip=req.headers.get('CF-Connecting-IP');if(!ip||ip.length>64)fail(400,'INVALID_CLIENT','Invalid client address');
  const id=crypto.randomUUID();
  const ready=await rpc(env,'registration_prepare',{p_auth_id:id,p_ip:await hash('register:'+ip),p_username:username,p_display:displayName,p_email:email,p_country:country,p_code_hash:await hash(code)});
  if(ready?.error)return rpcResult(ready);
  if(ready?.ready!==true)fail(503,'REGISTRATION_UNAVAILABLE','Registration temporarily unavailable.');
  // Never accept roles, IDs, metadata or confirmation flags from the browser.
  const res=await supabaseFetch(config(env)+'/auth/v1/admin/users',{method:'POST',headers:{apikey:env.SUPABASE_SECRET_KEY,'Content-Type':'application/json'},body:JSON.stringify({id,email,password,email_confirm:true})});
  if(res.status===429)fail(429,'RATE_LIMITED','Too many registration attempts. Try again later.');
  if(res.status===409||res.status===422||res.status===400){const e=await upstreamJson(res);if(['email_exists','user_already_exists'].includes(e?.error_code||e?.code))fail(409,'ACCOUNT_EXISTS','Username or email is already registered.');if(['weak_password','validation_failed'].includes(e?.error_code||e?.code))fail(400,'VALIDATION_ERROR','Email or password did not meet the authentication requirements.');}
  if(!res.ok)fail(503,'REGISTRATION_UNAVAILABLE','Registration temporarily unavailable.');
  const a=await upstreamJson(res);
  if(a.id!==id||!a.email_confirmed_at)fail(503,'REGISTRATION_UNAVAILABLE','Registration could not be confirmed.');
  const target=await rpc(env,'login_target',{p_identifier:email});
  if(target?.authId!==id)fail(503,'REGISTRATION_UNAVAILABLE','Registration could not be confirmed.');
  return json({registered:true},201);
}
// Stage 2A: only explicitly enrolled standalone practice challenges.
async function sessionHash(req){const raw=cookie(req);return raw?hash(raw):null;}
function rpcResult(data){if(!data||typeof data!=='object')fail(503,'DATABASE_UNAVAILABLE','Database operation unavailable.');if(data.error){const status=data.httpStatus;if(![400,401,403,404,409,429,503].includes(status))fail(503,'DATABASE_UNAVAILABLE','Database operation unavailable.');return json({error:data.error},status);}return json(data);}
function param(url,key,max,def=''){const v=url.searchParams.get(key)??def;if(v.length>max)fail(400,'VALIDATION_ERROR','Invalid query parameter');return v;}
function intParam(url,key,def,max){const v=param(url,key,6,String(def));if(!/^\d+$/.test(v)||Number(v)<1||Number(v)>max)fail(400,'VALIDATION_ERROR','Invalid pagination');return Number(v);}
async function flagDigests(env,flag){
 if(typeof env.FLAG_HMAC_PEPPER!=='string'||!(/^[a-f0-9]{64}$/i.test(env.FLAG_HMAC_PEPPER)))fail(503,'FLAG_KEY_NOT_CONFIGURED','Flag verification is not configured.');
 const enc=new TextEncoder();const key=await crypto.subtle.importKey('raw',enc.encode(env.FLAG_HMAC_PEPPER),{name:'HMAC',hash:'SHA-256'},false,['sign']);
 const [exact,folded]=await Promise.all([flag,flag.toLowerCase()].map(v=>crypto.subtle.sign('HMAC',key,enc.encode(v))));return [hex(exact),hex(folded)];
}
// Saved flags are encrypted with a separate server-only key. HMAC remains the scoring authority.
async function savedFlagKey(env){
 const k=env.FLAG_ENCRYPTION_KEY;if(typeof k!=='string'||! /^[a-f0-9]{64}$/i.test(k))fail(503,'FLAG_VAULT_KEY_MISSING','Flag display key is not configured.');
 return crypto.subtle.importKey('raw',Uint8Array.from(k.match(/../g),s=>parseInt(s,16)),{name:'AES-GCM'},false,['encrypt','decrypt']);
}
const flagAAD=(type,digest)=>new TextEncoder().encode('strawlabs-saved-flag-v1:'+type+':'+digest);
async function sealFlag(env,flag,type,digest){const iv=crypto.getRandomValues(new Uint8Array(12));const data=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:flagAAD(type,digest)},await savedFlagKey(env),new TextEncoder().encode(flag));return 'v1:'+hex(iv)+':'+hex(data);}
async function openFlag(env,r){
 if(!r||typeof r.envelope!=='string'||!/^v1:[a-f0-9]{24}:[a-f0-9]{34,2080}$/.test(r.envelope)||!['STATIC_EXACT','STATIC_CASE_INSENSITIVE'].includes(r.flagType)||! /^[a-f0-9]{64}$/.test(r.digest))fail(503,'FLAG_VAULT_INVALID','Saved flag could not be read.');
 const [,iv,ct]=r.envelope.split(':');const bytes=s=>Uint8Array.from(s.match(/../g),v=>parseInt(v,16));
 const key=await savedFlagKey(env);let flag;try{flag=new TextDecoder('utf-8',{fatal:true}).decode(await crypto.subtle.decrypt({name:'AES-GCM',iv:bytes(iv),additionalData:flagAAD(r.flagType,r.digest)},key,bytes(ct)));}catch{fail(503,'FLAG_VAULT_INVALID','Saved flag could not be read.');}
 const [a,b]=await flagDigests(env,flag);if(!secureEq(r.digest,r.flagType==='STATIC_EXACT'?a:b))fail(503,'FLAG_VAULT_INVALID','Saved flag could not be verified.');return flag;
}
async function savedFlagRoute(req,env,scope,id,op){
 origin(req);const s=await session(req,env),csrf=req.headers.get('X-CSRF-Token');if(!secureEq(csrf,s.csrfToken))fail(403,'CSRF_INVALID','Invalid CSRF token.');
 if(!s.user.roles.some(r=>['SUPER_ADMIN','PLATFORM_ADMIN'].includes(r)))fail(403,'FORBIDDEN','Administrator required.');
 const args={p_hash:await sessionHash(req),p_csrf:csrf,p_scope:scope,p_id:id,p_op:op,p_data:{}};
 if(op==='record'){const b=await body(req);if(typeof b.flagValue!=='string'||!b.flagValue.trim()||b.flagValue.trim().length>256)fail(400,'VALIDATION_ERROR','Enter the original flag.');const flag=b.flagValue.trim();const [a,z]=await flagDigests(env,flag);args.p_data={exact:a,folded:z,exactEnvelope:await sealFlag(env,flag,'STATIC_EXACT',a),foldedEnvelope:await sealFlag(env,flag,'STATIC_CASE_INSENSITIVE',z)};}
 const r=await rpc(env,'admin_saved_flag',args);if(r?.error)return rpcResult(r);if(op==='record')return rpcResult(r);if(r?.available===false)return json({available:false});return json({available:true,flagValue:await openFlag(env,r)});
}
// Stage 3: fixed-route RPC dispatch. Database functions independently enforce role, ownership and CSRF.
async function adminCall(req,env,name,op,id='',data={}){
  const raw=cookie(req);if(!raw)fail(401,'UNAUTHORIZED','Login required.');
  const write=!['GET','HEAD'].includes(req.method);let csrf=null;
  if(write){origin(req);csrf=req.headers.get('X-CSRF-Token');if(!validToken(csrf))fail(403,'CSRF_INVALID','Invalid CSRF token.');}
  const args={p_hash:await hash(raw)};
  if(name==='admin_challenge'||name==='admin_users'||name==='notifications_access'||name==='admin_settings'||name==='edge_admin_hint'||name==='edge_participant_hint'||name==='edge_attachment_access'||name==='edge_announcements'||name==='solo_admin'||name==='edge_pages'||name==='solo_ops'||name==='competition_experience'||name==='admin_flag_write'||name==='admin_event_delete')Object.assign(args,{p_csrf:csrf,p_op:op,p_id:id,p_data:data});
  if(name==='admin_audit_list')args.p_data=data;
  return rpcResult(await rpc(env,name,args));
}
async function checkedAdminBody(req,env,flagMode=false){
  // Reject unauthenticated and cross-site requests before parsing or hashing flags.
  origin(req);const s=await session(req,env);if(!secureEq(req.headers.get('X-CSRF-Token'),s.csrfToken))fail(403,'CSRF_INVALID','Invalid CSRF token.');
  const b=await body(req,32768);if(Object.hasOwn(b,'flagEnvelope'))fail(400,'VALIDATION_ERROR','Client flag envelopes are not accepted.');if(flagMode){
    const f=b.flagConfig??(Object.hasOwn(b,'flagValue')?{flagType:b.flagType,flagValue:b.flagValue}:null);
    if(Object.hasOwn(b,'digest')||Object.hasOwn(b,'flagDigest')||(!f&&Object.hasOwn(b,'flagType')))fail(400,'VALIDATION_ERROR','Raw flag configuration required.');
    if(f!==null){if(!s.user.permissions.includes('challenge:flag:configure'))fail(403,'FORBIDDEN','Flag configuration permission required.');
      if(!f||!['STATIC_EXACT','STATIC_CASE_INSENSITIVE'].includes(f.flagType)||typeof f.flagValue!=='string'||!f.flagValue.trim()||f.flagValue.trim().length>256)fail(400,'VALIDATION_ERROR','Only static flags of up to 256 characters are supported.');
      const [exact,folded]=await flagDigests(env,f.flagValue.trim());
      delete b.flagConfig;delete b.flagValue;delete b.dynamicPattern;b.flagType=f.flagType;b.digest=f.flagType==='STATIC_EXACT'?exact:folded;b.flagEnvelope=await sealFlag(env,f.flagValue.trim(),b.flagType,b.digest);
    }
  }
  return b;
}
// New administrators must be separate accounts; no client-supplied role is accepted.
async function createAdmin(req,env){
  origin(req);
  const s=await session(req,env),csrf=req.headers.get('X-CSRF-Token');
  if(!secureEq(csrf,s.csrfToken))fail(403,'CSRF_INVALID','Invalid CSRF token.');
  if(!s.user.roles.includes('SUPER_ADMIN')||!s.user.permissions.includes('admin:roles:assign')||!s.user.permissions.includes('user:manage'))fail(403,'FORBIDDEN','Super administrator required.');
  const b=await body(req);
  const username=b.username,displayName=typeof b.displayName==='string'?b.displayName.trim():'',email=typeof b.email==='string'?b.email.trim().toLowerCase():'',password=b.password;
  if(Object.keys(b).some(k=>!['username','displayName','email','password'].includes(k))||typeof username!=='string'||!/^[a-zA-Z0-9_]{3,24}$/.test(username)||displayName.length<2||displayName.length>48||email.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||typeof password!=='string'||password.length<12||new TextEncoder().encode(password).length>72)fail(400,'VALIDATION_ERROR','Invalid administrator details. Use a password of at least 12 characters and at most 72 UTF-8 bytes.');
  const id=crypto.randomUUID();
  const ready=await rpc(env,'admin_create_prepare',{p_hash:await hash(cookie(req)),p_csrf:csrf,p_auth_id:id,p_username:username,p_display:displayName,p_email:email});
  if(ready?.error)return rpcResult(ready);
  if(ready?.ready!==true)fail(503,'ADMIN_CREATE_UNAVAILABLE','Administrator creation unavailable.');
  const res=await supabaseFetch(config(env)+'/auth/v1/admin/users',{method:'POST',headers:{apikey:env.SUPABASE_SECRET_KEY,'Content-Type':'application/json'},body:JSON.stringify({id,email,password,email_confirm:true})});
  if(res.status===429)fail(429,'RATE_LIMITED','Try again later.');
  if([400,409,422].includes(res.status)){const e=await upstreamJson(res);if(['email_exists','user_already_exists'].includes(e?.error_code||e?.code))fail(409,'ACCOUNT_EXISTS','Username or email is already registered.');if(['weak_password','validation_failed'].includes(e?.error_code||e?.code))fail(400,'VALIDATION_ERROR','Email or password did not meet the authentication requirements.');}
  if(!res.ok)fail(503,'ADMIN_CREATE_UNAVAILABLE','Administrator creation unavailable. Check Manage Users before retrying.');
  const a=await upstreamJson(res);
  if(a.id!==id||!a.email_confirmed_at)fail(503,'ADMIN_CREATE_UNAVAILABLE','Administrator creation could not be confirmed. Check Manage Users.');
  const target=await rpc(env,'login_target',{p_identifier:email});
  if(target?.authId!==id)fail(503,'ADMIN_CREATE_UNAVAILABLE','Administrator creation could not be confirmed. Check Manage Users.');
  return json({created:true,username,role:'PLATFORM_ADMIN'},201);
}
async function resetParticipantPassword(req,env,id){
  origin(req);const ss=await session(req,env);const csrf=req.headers.get('X-CSRF-Token');
  if(!secureEq(csrf,ss.csrfToken)||!ss.user.roles.includes('SUPER_ADMIN')||!ss.user.permissions.includes('user:manage'))fail(403,'FORBIDDEN','Super administrator and valid CSRF required.');
  const b=await body(req);const reason=typeof b.reason==='string'?b.reason.trim():'';
  if(Object.keys(b).some(k=>!['reason','password','identityVerified'].includes(k))||b.identityVerified!==true||reason.length<3||reason.length>500||typeof b.password!=='string'||b.password.length<12||new TextEncoder().encode(b.password).length>72)fail(400,'VALIDATION_ERROR','Confirm identity and enter a password of at least 12 characters (maximum 72 UTF-8 bytes).');
  const args={p_hash:await hash(cookie(req)),p_csrf:csrf,p_id:id};
  const target=await rpc(env,'password_reset_prepare',{...args,p_reason:reason});if(target?.error)return rpcResult(target);
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(target?.authId||''))fail(503,'RESET_UNAVAILABLE','Password reset target unavailable.');
  const response=await supabaseFetch(config(env)+'/auth/v1/admin/users/'+target.authId,{method:'PUT',headers:{apikey:env.SUPABASE_SECRET_KEY,'Content-Type':'application/json'},body:JSON.stringify({password:b.password})});
  if(response.status===429)fail(429,'RATE_LIMITED','Too many reset attempts.');
  if(!response.ok)fail(503,'RESET_UNAVAILABLE','Password update was not confirmed. Check account and audit log before retrying.');
  const updated=await upstreamJson(response);if(updated.id!==target.authId)fail(503,'RESET_UNAVAILABLE','Password update was not confirmed.');
  return rpcResult(await rpc(env,'password_reset_complete',{...args,p_auth_id:target.authId}));
}
async function adminRoutes(req,env,url){
  const p=url.pathname,m=req.method;
  if(p==='/api/v1/admin/settings'&&m==='GET')return adminCall(req,env,'admin_settings','get');
  if(p==='/api/v1/admin/settings/reset'&&m==='POST')return adminCall(req,env,'admin_settings','reset');
  if(p==='/api/v1/admin/settings'&&m==='PATCH'){
    const b=await checkedAdminBody(req,env);if(Object.hasOwn(b,'registrationCodeHash'))fail(400,'VALIDATION_ERROR','Invalid registration code field.');
    if(Object.hasOwn(b,'registrationCode')){const code=b.registrationCode;if(code!==null&&(typeof code!=='string'||code.trim().length<8||code.trim().length>64))fail(400,'VALIDATION_ERROR','Registration code must be 8 to 64 characters.');b.registrationCodeHash=code===null?null:await hash(code.trim());delete b.registrationCode;}
    return adminCall(req,env,'admin_settings','edit','',b);
  }
  if(m==='GET'&&p==='/api/v1/admin/overview')return adminCall(req,env,'admin_overview','get');
  if(m==='GET'&&p==='/api/v1/admin/audit-logs')return adminCall(req,env,'admin_audit_list','list','',{page:intParam(url,'page',1,10000),limit:intParam(url,'limit',25,50),...Object.fromEntries(['actor','category','action','entityType','entityId','startDate','endDate'].map(k=>[k,param(url,k,120)]))});
  if(m==='GET'&&p==='/api/v1/admin/challenges')return adminCall(req,env,'admin_challenge','list');
  let match=p.match(/^\/api\/v1\/admin\/challenges\/([a-zA-Z0-9_-]{1,64})$/);
  if(m==='GET'&&match)return adminCall(req,env,'admin_challenge','get',match[1]);
  if(m==='POST'&&p==='/api/v1/challenges'){const b=await checkedAdminBody(req,env,true);return adminCall(req,env,b.flagEnvelope?'admin_flag_write':'admin_challenge',b.flagEnvelope?'practice-create':'create','',b);}
  match=p.match(/^\/api\/v1\/challenges\/([a-zA-Z0-9_-]{1,64})(?:\/(transition|flag))?$/);
  if(match){
    const op=(!match[2]&&m==='PATCH')?'edit':(!match[2]&&m==='DELETE')?'delete':(match[2]==='transition'&&m==='POST')?'transition':(match[2]==='flag'&&['POST','PUT'].includes(m))?'flag':null;
    if(op){const b=op==='delete'?{}:await checkedAdminBody(req,env,op==='flag');return adminCall(req,env,b.flagEnvelope?'admin_flag_write':'admin_challenge',b.flagEnvelope?'practice-flag':op,match[1],b);}
  }
  const resetMatch=p.match(/^\/api\/v1\/admin\/users\/([a-zA-Z0-9_-]{1,64})\/password-reset$/);
  if(m==='POST'&&resetMatch)return resetParticipantPassword(req,env,resetMatch[1]);
  if(m==='POST'&&p==='/api/v1/admin/users/create-admin')return createAdmin(req,env);
  if(m==='GET'&&p==='/api/v1/admin/users')return adminCall(req,env,'admin_users','list','',{page:intParam(url,'page',1,10000),limit:intParam(url,'limit',20,50),search:param(url,'search',120),status:param(url,'status',20),role:param(url,'role',32)});
  match=p.match(/^\/api\/v1\/admin\/users\/([a-zA-Z0-9_-]{1,64})(?:\/(roles|suspend|ban|restore)(?:\/([A-Z_]{1,32}))?)?$/);
  if(match){const [,id,action,role]=match;
    if(m==='GET'&&!action)return adminCall(req,env,'admin_users','get',id);
    if(m==='POST'&&!role&&action)return adminCall(req,env,'admin_users',action==='roles'?'assign':action,id,await checkedAdminBody(req,env));
    if(m==='DELETE'&&action==='roles'&&role)return adminCall(req,env,'admin_users','revoke',id,{roleName:role});
  }
  return null;
}

const ATTACHMENT_MAX=2097152;
const BUCKET='strawlabs-attachments';
const safeName=s=>typeof s==='string'&&/^[A-Za-z0-9][A-Za-z0-9._ -]{0,119}$/.test(s)&&!s.includes('..')&&/\.(txt|log|csv|json|pcap|pcapng|png|jpg|jpeg|bin|dat|hex|pdf)$/i.test(s);
const safeOpaqueName=s=>typeof s==='string'&&/^[A-Za-z0-9][A-Za-z0-9._ -]{0,119}$/.test(s)&&!s.includes('..')&&!s.endsWith('.')&&!s.endsWith(' ');
const safeStorageKey=s=>typeof s==='string'&&/^v1\/c[a-f0-9]{24}$/.test(s);
async function attachmentUpload(req,env,challengeId,rpcName='edge_attachment_access'){
  origin(req);const ss=await session(req,env);const csrf=req.headers.get('X-CSRF-Token');if(!secureEq(csrf,ss.csrfToken))fail(403,'CSRF_INVALID','Invalid CSRF token.');if(!ss.user.permissions.includes('challenge:edit'))fail(403,'FORBIDDEN','Challenge edit permission required.');
  const contentType=req.headers.get('Content-Type')||'';if(contentType.length>250||!/^multipart\/form-data;\s*boundary=/i.test(contentType))fail(415,'INVALID_CONTENT_TYPE','Expected a multipart file upload.');
  const bytes=await readBounded(req,ATTACHMENT_MAX+16384);let form;try{form=await new Response(bytes,{headers:{'Content-Type':contentType}}).formData();}catch{fail(400,'VALIDATION_ERROR','Invalid multipart upload.');}
  const parts=[...form.entries()];if(parts.length!==1||parts[0][0]!=='file'||typeof parts[0][1]==='string')fail(400,'VALIDATION_ERROR','Exactly one file is required.');
  const file=parts[0][1];if(!(rpcName==='solo_ops'?safeOpaqueName(file.name):safeName(file.name))||file.size<1||file.size>ATTACHMENT_MAX)fail(400,'VALIDATION_ERROR','Use a safe file name and a file no larger than 2 MiB.');
  const data=await file.arrayBuffer();const digest=hex(await crypto.subtle.digest('SHA-256',data));const args={p_hash:await hash(cookie(req)),p_csrf:csrf,p_id:challengeId};
  const reservation=await rpc(env,rpcName,{...args,p_op:'prepare',p_data:{originalName:file.name,sizeBytes:file.size,sha256:digest}});if(reservation?.error)return rpcResult(reservation);
  if(!safeStorageKey(reservation?.storageKey)||!/^c[a-f0-9]{24}$/.test(reservation?.attachmentId)||reservation.storageKey!=='v1/'+reservation.attachmentId)fail(503,'STORAGE_UNAVAILABLE','Invalid upload reservation.');
  const response=await supabaseFetch(config(env)+'/storage/v1/object/'+BUCKET+'/'+reservation.storageKey,{method:'POST',headers:{apikey:env.SUPABASE_SECRET_KEY,'Content-Type':'application/octet-stream','x-upsert':'false','Cache-Control':'no-store'},body:data});
  if(!response.ok)fail(503,'STORAGE_UNAVAILABLE','Storage upload failed. Verify the private bucket exists.');
  // No deletion on ambiguous commit errors: a committed attachment must never lose its object.
  return rpcResult(await rpc(env,rpcName,{...args,p_op:'commit',p_data:{attachmentId:reservation.attachmentId}}));
}
async function attachmentDownload(req,env,id,rpcName='edge_attachment_access'){
  const raw=cookie(req);if(!raw)fail(401,'UNAUTHORIZED','Login required.');
  const result=await rpc(env,rpcName,{p_hash:await hash(raw),p_csrf:null,p_id:id,p_op:'download',p_data:{}});if(result?.error)return rpcResult(result);
  if(!safeStorageKey(result?.storageKey)||!(rpcName==='solo_ops'?safeOpaqueName(result.originalName):safeName(result.originalName))||!Number.isInteger(result.sizeBytes)||result.sizeBytes<1||result.sizeBytes>ATTACHMENT_MAX)fail(503,'STORAGE_UNAVAILABLE','Invalid attachment metadata.');
  const response=await supabaseFetch(config(env)+'/storage/v1/object/authenticated/'+BUCKET+'/'+result.storageKey,{method:'GET',headers:{apikey:env.SUPABASE_SECRET_KEY}});
  if(!response.ok||!response.body)fail(503,'STORAGE_UNAVAILABLE','Attachment is unavailable.');
  const len=response.headers.get('Content-Length');
  if(len!==null&&(!/^\d+$/.test(len)||Number(len)!==result.sizeBytes)){
    void response.body.cancel().catch(()=>{});
    fail(503,'STORAGE_UNAVAILABLE','Attachment size mismatch.');
  }
  // Validate actual bytes even if upstream omits or misreports Content-Length.
  // Files are bounded to 2 MiB; never stream unexpected excess data to a browser.
  let bytes;
  try{bytes=await readBounded(response,result.sizeBytes);}catch{fail(503,'STORAGE_UNAVAILABLE','Attachment size mismatch.');}
  if(bytes.byteLength!==result.sizeBytes)fail(503,'STORAGE_UNAVAILABLE','Attachment size mismatch.');
  return new Response(bytes,{headers:{...API_SECURITY,'Content-Type':'application/octet-stream','Content-Disposition':`attachment; filename="${result.originalName}"`}});
}
async function contentRoutes(req,env,url){
  const p=url.pathname,m=req.method;
  let v=p.match(/^\/api\/v1\/attachments\/([a-zA-Z0-9_-]{1,64})\/download$/);if(v&&m==='GET')return attachmentDownload(req,env,v[1]);
  v=p.match(/^\/api\/v1\/challenges\/([a-zA-Z0-9_-]{1,64})\/attachments$/);if(v&&m==='POST')return attachmentUpload(req,env,v[1]);
  v=p.match(/^\/api\/v1\/admin\/challenges\/([a-zA-Z0-9_-]{1,64})\/hints$/);if(v&&m==='GET')return adminCall(req,env,'edge_admin_hint','list',v[1]);
  v=p.match(/^\/api\/v1\/challenges\/([a-zA-Z0-9_-]{1,64})\/hints(?:\/([a-zA-Z0-9_-]{1,64})(?:\/(unlock))?)?$/);
  if(v){if(m==='POST'&&v[3]==='unlock')return adminCall(req,env,'edge_participant_hint','unlock',v[1],{hintId:v[2]});if(m==='POST'&&!v[2])return adminCall(req,env,'edge_admin_hint','create',v[1],await checkedAdminBody(req,env));if(m==='PATCH'&&v[2]&&!v[3])return adminCall(req,env,'edge_admin_hint','edit',v[1],{...await checkedAdminBody(req,env),hintId:v[2]});if(m==='DELETE'&&v[2]&&!v[3])return adminCall(req,env,'edge_admin_hint','delete',v[1],{hintId:v[2]});}
  return null;
}

async function participantRoutes(req,env,url){
 const p=url.pathname,m=req.method;
 if(p==='/api/v1/notifications'&&m==='GET'){const unread=param(url,'unreadOnly',5,'false');if(!['true','false'].includes(unread))fail(400,'VALIDATION_ERROR','Invalid notification filter.');return adminCall(req,env,'notifications_access','list','',{unreadOnly:unread==='true',page:intParam(url,'page',1,10000),limit:intParam(url,'limit',25,50)});}
 if(p==='/api/v1/notifications/read-all'&&m==='POST')return adminCall(req,env,'notifications_access','read-all');
 let match=p.match(/^\/api\/v1\/notifications\/([a-zA-Z0-9_-]{1,64})\/read$/);if(match&&m==='PATCH')return adminCall(req,env,'notifications_access','read',match[1]);
 match=p.match(/^\/api\/v1\/users\/([a-zA-Z0-9_]{1,32})\/achievements$/);if(match&&m==='GET')return rpcResult(await rpc(env,'edge_profile',{p_hash:await sessionHash(req),p_username:match[1]}));
 if(p==='/api/v1/users/me/privacy'&&m==='PATCH'){const b=await checkedAdminBody(req,env);if(typeof b.showAchievementsOnProfile!=='boolean')fail(400,'VALIDATION_ERROR','Boolean setting required.');return rpcResult(await rpc(env,'edge_privacy',{p_hash:await sessionHash(req),p_csrf:req.headers.get('X-CSRF-Token'),p_show:b.showAchievementsOnProfile}));}
 if(p==='/api/v1/announcements'&&m==='GET')return rpcResult(await rpc(env,'edge_announcements',{p_hash:null,p_csrf:null,p_op:'list',p_id:'',p_data:{}}));
 if(p==='/api/v1/admin/announcements'&&m==='POST')return adminCall(req,env,'edge_announcements','create','',await checkedAdminBody(req,env));
 match=p.match(/^\/api\/v1\/announcements\/([a-zA-Z0-9_-]{1,64})$/);if(match&&m==='PATCH')return adminCall(req,env,'edge_announcements','edit',match[1],await checkedAdminBody(req,env));if(match&&m==='DELETE')return adminCall(req,env,'edge_announcements','delete',match[1]);
 return null;
}

// Fixed operations; public recovery never checks account existence.
async function experienceRoutes(req,env,url){
 const p=url.pathname,m=req.method;
 if(p==='/api/v1/auth/recovery-request'&&m==='POST'){
  origin(req);const ip=req.headers.get('CF-Connecting-IP');if(!ip||ip.length>64)fail(400,'INVALID_CLIENT','Invalid client address');
  const b=await body(req);if(typeof b.identifier!=='string'||typeof b.contact!=='string'||b.identifier.trim().length<3||b.identifier.length>254||b.contact.trim().length<3||b.contact.length>254)fail(400,'VALIDATION_ERROR','Invalid recovery request.');
  return rpcResult(await rpc(env,'recovery_request_submit',{p_ip:await hash('recovery:'+ip),p_identifier:b.identifier.trim(),p_contact:b.contact.trim()}));
 }
 const bulk=p.match(/^\/api\/v1\/admin\/solo\/events\/(c[a-f0-9]{24})\/bulk-import$/);
 if(bulk&&m==='POST'){
  origin(req);const sess=await session(req,env);const csrf=req.headers.get('X-CSRF-Token');if(!secureEq(csrf,sess.csrfToken))fail(403,'CSRF_INVALID','Invalid CSRF token.');
  if(!sess.user.roles.some(r=>['SUPER_ADMIN','PLATFORM_ADMIN'].includes(r))||!['competition:manage','challenge:edit','challenge:flag:configure'].every(p=>sess.user.permissions.includes(p)))fail(403,'FORBIDDEN','Event and challenge permissions required.');
  const b=await body(req,180000);if(!Array.isArray(b.rows)||b.rows.length<1||b.rows.length>20)fail(400,'VALIDATION_ERROR','Import 1-20 challenges.');
  const rows=[];
  for(const r of b.rows){
   if(!r||typeof r!=='object'||Array.isArray(r)||Object.keys(r).some(k=>!['title','description','category','difficulty','connectionInfo','initialPoints','minPoints','decay','scoring','bonus','maxAttempts','flagType','flagValue','visibility'].includes(k))||r.visibility!=='PRIVATE'||!['STATIC_EXACT','STATIC_CASE_INSENSITIVE'].includes(r.flagType)||typeof r.flagValue!=='string'||!r.flagValue.trim()||r.flagValue.trim().length>256||r.flagValue==='REPLACE_WITH_REAL_FLAG')fail(400,'VALIDATION_ERROR','Invalid private challenge row.');
   const textOk=(v,min,max)=>typeof v==='string'&&v.trim().length>=min&&v.length<=max;
   const numberOk=(v,min,max)=>Number.isInteger(v)&&v>=min&&v<=max;
   if(!textOk(r.title,3,120)||!textOk(r.description,1,8000)||!textOk(r.category,1,48)||!textOk(r.connectionInfo,0,1000)||!['BEGINNER','EASY','MEDIUM','HARD','EXPERT'].includes(r.difficulty)||!['STATIC','DYNAMIC'].includes(r.scoring)||!numberOk(r.initialPoints,1,10000)||!numberOk(r.minPoints,1,r.initialPoints)||!numberOk(r.decay,1,10000)||!numberOk(r.bonus,0,10000)||!numberOk(r.maxAttempts,0,10000)||(r.scoring==='STATIC'&&r.minPoints!==r.initialPoints))fail(400,'VALIDATION_ERROR','Invalid challenge configuration.');
   const [a,z]=await flagDigests(env,r.flagValue.trim());const {flagValue,...row}=r;const digest=r.flagType==='STATIC_EXACT'?a:z;rows.push({...row,digest,flagEnvelope:await sealFlag(env,flagValue.trim(),r.flagType,digest)});
  }
  return rpcResult(await rpc(env,'admin_flag_write',{p_hash:await sessionHash(req),p_csrf:csrf,p_op:'event-bulk',p_id:bulk[1],p_data:{rows}}));
 }
 if(p==='/api/v1/admin/recovery'&&m==='GET')return adminCall(req,env,'competition_experience','recovery-list');
 let x=p.match(/^\/api\/v1\/admin\/recovery\/(c[a-f0-9]{24})\/close$/);
 if(x&&m==='POST')return adminCall(req,env,'competition_experience','recovery-close',x[1]);
 x=p.match(/^\/api\/v1\/solo\/events\/([a-z0-9-]{1,64})\/(notices|my-issues|issue-create)$/);
 if(x){if(m==='GET'&&x[2]==='notices')return rpcResult(await rpc(env,'competition_experience',{p_hash:null,p_csrf:null,p_op:'notices',p_id:x[1],p_data:{}}));
 if(m==='GET'&&x[2]==='my-issues')return adminCall(req,env,'competition_experience','my-issues',x[1]);
 if(m==='POST'&&x[2]==='issue-create'){const b=await checkedAdminBody(req,env);return adminCall(req,env,'competition_experience','issue-create',x[1],{challengeId:b.challengeId,message:b.message});}}
 x=p.match(/^\/api\/v1\/admin\/solo\/events\/(c[a-f0-9]{24})\/(staff-list|notice-create|notice-withdraw|issue-close)$/);
 if(x){if(m==='GET'&&x[2]==='staff-list')return adminCall(req,env,'competition_experience','staff-list',x[1]);if(m==='POST'&&x[2]!=='staff-list')return adminCall(req,env,'competition_experience',x[2],x[1],await checkedAdminBody(req,env));}
 return null;
}

// Solo event API uses isolated event RPCs; never falls through to practice scoring.
async function soloRoutes(req,env,url){
  const p=url.pathname,m=req.method;
  let ops=p.match(/^\/api\/v1\/admin\/solo\/events\/(c[a-f0-9]{24})\/(participants|submissions|results|disqualify|reinstate|finalize)$/);
  if(ops){const [,id,op]=ops;
    if(m==='GET'&&['participants','submissions','results'].includes(op))return adminCall(req,env,'solo_ops',op,id,{page:intParam(url,'page',1,10000),limit:intParam(url,'limit',50,100),userId:param(url,'userId',64),challengeId:param(url,'challengeId',64)});
    if(m==='POST'&&['disqualify','reinstate','finalize'].includes(op))return adminCall(req,env,'solo_ops',op,id,await checkedAdminBody(req,env));
  }
  ops=p.match(/^\/api\/v1\/admin\/solo\/challenges\/(c[a-f0-9]{24})\/(content|attachments|hint-save|hint-delete|file-delete)$/);
  if(ops){const [,id,op]=ops;
    if(m==='GET'&&op==='content')return adminCall(req,env,'solo_ops','admin-content',id);
    if(m==='POST'&&op==='attachments')return attachmentUpload(req,env,id,'solo_ops');
    if(m==='POST'&&['hint-save','hint-delete','file-delete'].includes(op))return adminCall(req,env,'solo_ops',op,id,await checkedAdminBody(req,env));
  }
  ops=p.match(/^\/api\/v1\/solo\/challenges\/(c[a-f0-9]{24})\/(content|unlock)$/);
  if(ops&&m==='GET'&&ops[2]==='content')return adminCall(req,env,'solo_ops','content',ops[1]);
  if(ops&&m==='POST'&&ops[2]==='unlock')return adminCall(req,env,'solo_ops','unlock',ops[1],await checkedAdminBody(req,env));
  ops=p.match(/^\/api\/v1\/solo\/attachments\/(c[a-f0-9]{24})\/download$/);
  if(ops&&m==='GET')return attachmentDownload(req,env,ops[1],'solo_ops');
  if(m==='GET'&&p==='/api/v1/health/operations')return rpcResult(await rpc(env,'solo_operations_health'));
  if(m==='GET'&&p==='/api/v1/health/solo')return rpcResult(await rpc(env,'solo_health'));
  if(m==='GET'&&p==='/api/v1/solo/events')return rpcResult(await rpc(env,'solo_read',{p_hash:await sessionHash(req),p_op:'list',p_slug:'',p_page:1,p_limit:25}));
  let match=p.match(/^\/api\/v1\/solo\/events\/([a-z0-9-]{1,64})(?:\/(challenges|board|register|submit))?$/);
  if(match){const [,slug,action]=match;
    if(m==='GET'&&[undefined,'challenges','board'].includes(action))return rpcResult(await rpc(env,'solo_read',{p_hash:await sessionHash(req),p_op:action||'get',p_slug:slug,p_page:intParam(url,'page',1,10000),p_limit:intParam(url,'limit',25,100)}));
    if(m==='POST'&&['register','submit'].includes(action)){
      origin(req);const raw=cookie(req);if(!raw)fail(401,'UNAUTHORIZED','Login required.');const csrf=req.headers.get('X-CSRF-Token');if(!validToken(csrf))fail(403,'CSRF_INVALID','Invalid CSRF token.');
      let cid='',exact=null,folded=null;
      if(action==='submit'){const b=await body(req);cid=b.challengeId;const flag=typeof b.flag==='string'?b.flag.trim():'';if(typeof cid!=='string'||!/^c[a-f0-9]{24}$/.test(cid)||!flag||flag.length>256)fail(400,'VALIDATION_ERROR','Invalid challenge or flag.');[exact,folded]=await flagDigests(env,flag);}
      return rpcResult(await rpc(env,'solo_write',{p_hash:await hash(raw),p_csrf:csrf,p_op:action,p_slug:slug,p_challenge:cid,p_exact:exact,p_folded:folded}));
    }
  }
  if(p==='/api/v1/admin/solo/events'){
    if(m==='GET')return adminCall(req,env,'solo_admin','list');
    if(m==='POST')return adminCall(req,env,'solo_admin','create','',await checkedAdminBody(req,env));
  }
  match=p.match(/^\/api\/v1\/admin\/solo\/events\/(c[a-f0-9]{24})(?:\/(edit|publish|cancel|extend|registration|challenge-save|challenge-delete|challenge-release|delete))?$/);
  if(match){const [,id,op]=match;
    if(m==='GET'&&!op)return adminCall(req,env,'solo_admin','get',id);
    if(m==='POST'&&op){
      const b=await checkedAdminBody(req,env);
      if(op==='challenge-save'){
        if(Object.hasOwn(b,'digest')||Object.hasOwn(b,'flagDigest'))fail(400,'VALIDATION_ERROR','Client digests are not accepted.');
        const flag=b.flagValue;
        if(!['STATIC_EXACT','STATIC_CASE_INSENSITIVE'].includes(b.flagType)||typeof flag!=='string'||flag.trim().length>256||(!flag.trim()&&!b.id))fail(400,'VALIDATION_ERROR','Enter a valid static flag.');
        if(flag.trim()){const [a,z]=await flagDigests(env,flag.trim());b.digest=b.flagType==='STATIC_EXACT'?a:z;b.flagEnvelope=await sealFlag(env,flag.trim(),b.flagType,b.digest);}
        delete b.flagValue;
      }
      if(op==='delete')return adminCall(req,env,'admin_event_delete','delete',id,b);
      if(op==='challenge-save'&&b.flagEnvelope)return adminCall(req,env,'admin_flag_write','event-save',id,b);
      return adminCall(req,env,'solo_admin',op==='challenge-save'?'challenge-save-v2':op,id,b);
    }
  }
  return null;
}
// Stage 10: fixed operation mapping, no caller-selected RPC name.
async function platformManagementRoutes(req,env,url){
 const p=url.pathname,m=req.method;
 if(p==='/api/v1/platform/appearance'&&m==='GET')return rpcResult(await rpc(env,'platform_appearance'));
 const media=p.match(/^\/api\/v1\/page-media\/([a-zA-Z0-9_-]{1,64})$/);
 if(media&&m==='GET'){
  const r=await rpc(env,'page_media_read',{p_id:media[1]});
  if(!r||!['image/png','image/jpeg','image/webp'].includes(r.mime)||typeof r.content!=='string'||r.content.length>349528)fail(404,'NOT_FOUND','Image unavailable.');
  const data=Uint8Array.from(atob(r.content),c=>c.charCodeAt(0));
  if(data.length<12||data.length>262144)fail(404,'NOT_FOUND','Image unavailable.');
  return new Response(data,{headers:{...API_SECURITY,'Content-Type':r.mime,'Content-Disposition':'inline'}});
 }
 const match=p.match(/^\/api\/v1\/admin\/platform-v10\/(user-history|user-edit|awards|award-create|event-export|theme-save|media-list|media-create|media-delete)(?:\/([a-zA-Z0-9_-]{1,64}))?$/);
 if(!match)return null;
 const op=match[1],id=match[2]||'',read=['user-history','awards','event-export','media-list'].includes(op);
 if(m!==(read?'GET':'POST'))return null;
 if(!cookie(req))fail(401,'UNAUTHORIZED','Login required.');
 let csrf=null,b={};
 if(!read){origin(req);const s=await session(req,env);csrf=req.headers.get('X-CSRF-Token');if(!secureEq(csrf,s.csrfToken))fail(403,'CSRF_INVALID','Invalid CSRF token.');if(!s.user.roles.some(r=>['SUPER_ADMIN','PLATFORM_ADMIN'].includes(r)))fail(403,'FORBIDDEN','Administrator required.');b=await body(req,op==='media-create'?360000:4096);}
 return rpcResult(await rpc(env,'admin_platform_v10',{p_hash:await sessionHash(req),p_csrf:csrf,p_op:op,p_id:id,p_data:b}));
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
  if(m==='GET'&&p==='/api/v1/pages')return rpcResult(await rpc(env,'site_page_navigation',{p_hash:await sessionHash(req)}));
  if(m==='GET'&&/^\/api\/v1\/pages\/[a-z0-9-]{2,64}$/.test(p)){const page=await rpc(env,'site_page_read',{p_slug:p.split('/').pop(),p_hash:await sessionHash(req)});if(!page)fail(404,'NOT_FOUND','Page not found');return json(page);}
  const savedFlagMatch=p.match(/^\/api\/v1\/admin\/flags\/(practice|event)\/([a-zA-Z0-9_-]{1,64})\/(view|record)$/);
  if(m==='POST'&&savedFlagMatch)return savedFlagRoute(req,env,savedFlagMatch[1],savedFlagMatch[2],savedFlagMatch[3]);
  if(p==='/api/v1/admin/pages'){
    if(m==='GET')return adminCall(req,env,'edge_pages','list');
    if(m==='POST')return adminCall(req,env,'edge_pages','create','',await checkedAdminBody(req,env));
  }
  const pageMatch=p.match(/^\/api\/v1\/admin\/pages\/([a-zA-Z0-9_-]{1,64})$/);
  if(pageMatch){if(m==='GET')return adminCall(req,env,'edge_pages','get',pageMatch[1]);if(m==='PATCH')return adminCall(req,env,'edge_pages','edit',pageMatch[1],await checkedAdminBody(req,env));if(m==='DELETE')return adminCall(req,env,'edge_pages','delete',pageMatch[1]);}
  if(m==='POST'&&p==='/api/v1/auth/register')return register(req,env);
  if(m==='POST'&&p==='/api/v1/auth/login')return login(req,env);
  if(m==='GET'&&p==='/api/v1/auth/me')return json(await session(req,env));
  if(m==='POST'&&p==='/api/v1/auth/logout'){
    origin(req);const s=await session(req,env);if(!secureEq(req.headers.get('X-CSRF-Token'),s.csrfToken))fail(403,'CSRF_INVALID','Invalid or missing CSRF token');
    await rpc(env,'session_revoke',{p_hash:await hash(cookie(req))});return json({loggedOut:true},200,{'Set-Cookie':`${COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0`});
  }
  if(m==='GET'&&p==='/api/v1/dashboard/summary'){const raw=cookie(req);if(!raw)fail(401,'UNAUTHORIZED','Valid authenticated session required');const d=await rpc(env,'dashboard',{p_hash:await hash(raw)});if(!d)fail(401,'UNAUTHORIZED','Dashboard unavailable');return json(d);}
  if(m==='GET'&&p==='/api/v1/admin/ping'){const s=await session(req,env);if(!s.user.permissions.includes('audit:logs:read'))fail(403,'FORBIDDEN','Insufficient permissions');return json({authorized:true,userId:s.user.id,roles:s.user.roles});}
  if(m==='GET'&&p==='/api/v1/health/admin-content')return rpcResult(await rpc(env,'admin_content_status'));
  if(m==='GET'&&p==='/api/v1/health/practice')return rpcResult(await rpc(env,'practice_status'));
  if(m==='GET'&&p==='/api/v1/categories')return rpcResult(await rpc(env,'practice_categories'));
  if(m==='GET'&&p==='/api/v1/challenges'){
    if(url.searchParams.get('competitionSlug'))fail(503,'STAGING_NOT_MIGRATED','Competition challenges are not migrated yet.');
    const sort=param(url,'sort',16,'newest'),difficulty=param(url,'difficulty',16),hide=param(url,'hideSolved',5,'false');
    if(!['newest','points_asc','points_desc','title'].includes(sort)||!['','BEGINNER','EASY','MEDIUM','HARD','EXPERT'].includes(difficulty)||!['true','false'].includes(hide))fail(400,'VALIDATION_ERROR','Invalid challenge filter');
    return rpcResult(await rpc(env,'practice_list',{p_hash:await sessionHash(req),p_search:param(url,'search',80).trim(),p_category:param(url,'category',64),p_difficulty:difficulty,p_tag:param(url,'tag',32),p_sort:sort,p_hide:hide==='true',p_page:intParam(url,'page',1,10000),p_limit:intParam(url,'limit',20,50)}));
  }
  const detail=p.match(/^\/api\/v1\/challenges\/([a-zA-Z0-9_-]{1,64})(?:\/(attachments|hints|submit))?$/);
  if(detail&&m==='GET'&&detail[2]!=='submit'){
    if(detail[2]){
      if(!cookie(req))fail(401,'UNAUTHORIZED','Login required.');
      const d=await rpc(env,'practice_detail',{p_hash:await sessionHash(req),p_slug:detail[1]});if(d?.error)return rpcResult(d);
      if(detail[2]==='attachments'&&d?.challenge?.attachmentCount===0)return json({attachments:[]});
      if(detail[2]==='hints'&&d?.challenge?.hintCount===0)return json({challengeBasePoints:d.challenge.points,totalPenaltiesApplied:0,effectivePointsCurrent:d.challenge.points,allowNegativeScore:false,hints:[]});
      return adminCall(req,env,detail[2]==='attachments'?'edge_attachment_access':'edge_participant_hint','list',detail[1]);
    }
    return rpcResult(await rpc(env,'practice_detail',{p_hash:await sessionHash(req),p_slug:detail[1]}));
  }
  if(detail&&m==='POST'&&detail[2]==='submit'){
    origin(req);const raw=cookie(req);if(!raw)fail(401,'UNAUTHORIZED','Login required.');const csrf=req.headers.get('X-CSRF-Token');if(!validToken(csrf))fail(403,'CSRF_INVALID','Invalid CSRF token.');
    const b=await body(req);const flag=typeof b.flag==='string'?b.flag.trim():'';if(!flag||flag.length>256)fail(400,'VALIDATION_ERROR','Invalid flag.');
    const [exact,folded]=await flagDigests(env,flag);return rpcResult(await rpc(env,'practice_submit',{p_hash:await hash(raw),p_csrf:csrf,p_target:detail[1],p_exact:exact,p_folded:folded}));
  }
  if(m==='GET'&&p==='/api/v1/leaderboards/global'){
    if(param(url,'type',12,'INDIVIDUAL')!=='INDIVIDUAL')fail(503,'STAGING_NOT_MIGRATED','Team scoring is not migrated yet.');
    return rpcResult(await rpc(env,'practice_board',{p_hash:await sessionHash(req),p_page:intParam(url,'page',1,10000),p_limit:intParam(url,'limit',25,100)}));
  }
  const platformV10=await platformManagementRoutes(req,env,url);if(platformV10)return platformV10;
  const experience=await experienceRoutes(req,env,url);if(experience)return experience;
  const solo=await soloRoutes(req,env,url);if(solo)return solo;
  const participant=await participantRoutes(req,env,url);if(participant)return participant;
  const content=await contentRoutes(req,env,url);if(content)return content;
  const managed=await adminRoutes(req,env,url);if(managed)return managed;
  // Unmigrated routes are deliberately unavailable, not fake successful responses.
  fail(503,'STAGING_NOT_MIGRATED','This feature is not available in the staging migration yet.');
}
export default {async fetch(req,env){try{return await handle(req,env);}catch(e){if(e instanceof HttpError)return json({error:{code:e.code,message:e.message}},e.status);return json({error:{code:'SERVICE_UNAVAILABLE',message:'Staging backend temporarily unavailable.'}},503);}}};
