import { useEffect, useState } from 'react';
import { Card } from './ui/Card';
import { Spinner } from './ui/LoadingIndicator';
import { apiFetch } from '../lib/api';
interface Announcement { id:string; title:string; body:string; isPinned:boolean; publishedAt:string }
export function GlobalAnnouncements({manage=false}:{manage?:boolean}) {
 const [items,setItems]=useState<Announcement[]>([]);
 const [title,setTitle]=useState(''); const [body,setBody]=useState(''); const [pinned,setPinned]=useState(false); const [editing,setEditing]=useState('');
 const [busy,setBusy]=useState(false);const [activeAction,setActiveAction]=useState('');const [error,setError]=useState('');
 async function refresh(){try{const r=await apiFetch<{announcements:Announcement[]}>('/api/v1/announcements');setItems(r.announcements);setError('');}catch(e){setError(e instanceof Error?e.message:'Announcements unavailable');}}
 useEffect(()=>{void refresh();},[]);
 function clear(){setEditing('');setTitle('');setBody('');setPinned(false);}
 async function save(){if(busy)return;setBusy(true);setActiveAction('save');try{await apiFetch(editing?`/api/v1/announcements/${editing}`:'/api/v1/admin/announcements',{method:editing?'PATCH':'POST',body:JSON.stringify({title,body,isPinned:pinned})});clear();await refresh();}catch(e){setError(e instanceof Error?e.message:'Save failed');}finally{setBusy(false);setActiveAction('');}}
 async function remove(id:string){if(busy||!window.confirm('Delete this announcement?'))return;setBusy(true);setActiveAction('delete:'+id);try{await apiFetch(`/api/v1/announcements/${id}`,{method:'DELETE'});clear();await refresh();}catch(e){setError(e instanceof Error?e.message:'Delete failed');}finally{setBusy(false);setActiveAction('');}}
 return <div style={{marginBottom:24}}><Card><div className="dl-label">PLATFORM ANNOUNCEMENTS</div>
 {error&&<p role="alert">{error}</p>}
 {manage&&<form onSubmit={e=>{e.preventDefault();void save();}} style={{display:'grid',gap:10,margin:'12px 0'}}><label>Title <input className="dl-input" value={title} minLength={3} maxLength={120} required onChange={e=>setTitle(e.target.value)}/></label><label>Message <textarea className="dl-input" value={body} maxLength={5000} required onChange={e=>setBody(e.target.value)}/></label><label><input type="checkbox" checked={pinned} onChange={e=>setPinned(e.target.checked)}/> Pinned</label><div><button className="dl-btn" type="submit" disabled={busy} aria-busy={busy&&activeAction==='save'}>{busy&&activeAction==='save'&&<Spinner/>}{editing?'SAVE':'PUBLISH'}</button> <button className="dl-btn" type="button" onClick={clear} disabled={busy}>CLEAR</button></div></form>}
 {!items.length&&!error&&<p>No announcements.</p>}{items.map(a=><div key={a.id} style={{borderTop:'1px solid var(--border-hairline)',padding:'12px 0'}}><strong>{a.isPinned?'PINNED · ':''}{a.title}</strong><p style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{a.body}</p><small>{new Date(a.publishedAt).toLocaleString()}</small>{manage&&<div><button className="dl-btn" disabled={busy} onClick={()=>{setEditing(a.id);setTitle(a.title);setBody(a.body);setPinned(a.isPinned);}}>EDIT</button> <button className="dl-btn" disabled={busy} aria-busy={busy&&activeAction==='delete:'+a.id} onClick={()=>void remove(a.id)}>{busy&&activeAction==='delete:'+a.id&&<Spinner/>}DELETE</button></div>}</div>)}
 </Card></div>;
}
