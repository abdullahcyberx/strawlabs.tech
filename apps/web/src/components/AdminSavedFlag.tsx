import { useEffect, useState } from 'react';
import { useAuth } from '../context/AuthContext';
import { apiFetch } from '../lib/api';
import { Button } from './ui/Button';
import { Input } from './ui/Input';
export function AdminSavedFlag({scope,id}:{scope:'practice'|'event';id:string}){
 const {user}=useAuth();const allowed=user?.roles.some(r=>r==='SUPER_ADMIN'||r==='PLATFORM_ADMIN');
 const [value,setValue]=useState<string|null>(null),[missing,setMissing]=useState(false),[original,setOriginal]=useState(''),[error,setError]=useState(''),[busy,setBusy]=useState(false);
 useEffect(()=>{setValue(null);setOriginal('');setMissing(false);setError('');},[id,scope,user?.id]);
 useEffect(()=>{if(value===null)return;const t=window.setTimeout(()=>setValue(null),60000);return()=>window.clearTimeout(t);},[value]);
 const base=`/api/v1/admin/flags/${scope}/${encodeURIComponent(id)}`;
 async function view(){setBusy(true);setError('');setValue(null);setMissing(false);try{const r=await apiFetch<{available:boolean;flagValue?:string}>(base+'/view',{method:'POST',body:'{}'});if(r.available&&typeof r.flagValue==='string')setValue(r.flagValue);else setMissing(true);}catch(e){setError(e instanceof Error?e.message:'Unable to read flag.');}finally{setBusy(false);}}
 async function record(){setBusy(true);setError('');try{await apiFetch(base+'/record',{method:'POST',body:JSON.stringify({flagValue:original})});setOriginal('');setMissing(false);await view();}catch(e){setError(e instanceof Error?e.message:'Unable to record flag.');}finally{setBusy(false);}}
 if(!allowed)return null;
 return <div style={{margin:'8px 0',maxWidth:'100%'}}>{value===null?<Button type="button" variant="ghost" loading={busy} disabled={busy} onClick={()=>void view()}>VIEW SAVED FLAG</Button>:<><code style={{display:'block',overflowWrap:'anywhere',whiteSpace:'pre-wrap',userSelect:'all'}}>{value}</code><Button type="button" variant="ghost" onClick={()=>setValue(null)}>HIDE FLAG</Button></>}{missing&&<div><p>Older flags were stored as one-way digests. Enter the original flag to enable display without changing scoring.</p><Input id={`original-flag-${scope}-${id}`} label="ORIGINAL FLAG" type="text" value={original} onChange={e=>setOriginal(e.target.value)} autoComplete="off" autoCapitalize="none" spellCheck={false} maxLength={256}/><Button type="button" disabled={busy||!original.trim()} onClick={()=>void record()}>VERIFY AND SAVE FOR DISPLAY</Button></div>}{error&&<p role="alert">{error}</p>}</div>;
}
