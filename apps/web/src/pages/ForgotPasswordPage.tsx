import { useState } from 'react';
import { Link } from 'react-router-dom';
import { StrawLabsLogo } from '../components/ui/StrawLabsLogo';
import { Card } from '../components/ui/Card';
import { Input } from '../components/ui/Input';
import { Button } from '../components/ui/Button';
import { StatusBanner } from '../components/ui/StatusBanner';
import { apiFetch } from '../lib/api';

export function ForgotPasswordPage(){
 const [identifier,setIdentifier]=useState(''),[contact,setContact]=useState(''),[busy,setBusy]=useState(false),[done,setDone]=useState(false),[error,setError]=useState('');
 return <section className="dl-section"><div className="dl-container" style={{maxWidth:560}}><div className="dl-brand-auth"><StrawLabsLogo size={64}/></div><h1 className="dl-section-title">ACCOUNT RECOVERY</h1><Card><p>Request assistance from a StrawLabs Super Admin. Email verification and automatic reset links are not enabled. An organizer must verify your identity separately before changing your password.</p><p>Never include a password, flag, government ID or reset code in this request.</p>{error&&<StatusBanner kind="error" message={error}/>} {done?<StatusBanner kind="success" message="Request received. If recovery is possible, an administrator will contact you using the details provided. Account existence has not been confirmed."/>:<form className="solo-form" onSubmit={async e=>{e.preventDefault();if(busy)return;setBusy(true);setError('');try{await apiFetch('/api/v1/auth/recovery-request',{method:'POST',body:JSON.stringify({identifier,contact})});setDone(true);setIdentifier('');setContact('');}catch(e){setError(e instanceof Error?e.message:'Request unavailable.');}finally{setBusy(false);}}}><Input label="USERNAME OR ACCOUNT EMAIL" value={identifier} maxLength={254} required onChange={e=>setIdentifier(e.target.value)}/><Input label="CONTACT EMAIL OR ORGANIZER CONTACT HANDLE" value={contact} maxLength={254} required onChange={e=>setContact(e.target.value)}/><Button loading={busy} disabled={busy} type="submit">{busy?'SENDING...':'REQUEST ADMIN ASSISTANCE'}</Button></form>}<p><Link to="/login">Back to login</Link></p></Card></div></section>;
}
