import { useState, type FormEvent } from 'react';
import { Button, LinkButton } from '../components/ui/Button';
import { Card } from '../components/ui/Card';
import { Input } from '../components/ui/Input';
import { StatusBanner } from '../components/ui/StatusBanner';
import { useAuth } from '../context/AuthContext';
import { ApiClientError, apiFetch } from '../lib/api';

export function AdminCreatePage() {
  const { user } = useAuth();
  const allowed = Boolean(user?.roles.includes('SUPER_ADMIN') && user.permissions.includes('admin:roles:assign') && user.permissions.includes('user:manage'));
  const [username, setUsername] = useState('');
  const [displayName, setDisplayName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  async function create(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!allowed || busy) return;
    setError(''); setNotice('');
    if (password !== confirm || new TextEncoder().encode(password).length > 72) {
      setError('Passwords must match and be at most 72 UTF-8 bytes.'); return;
    }
    setBusy(true);
    try {
      const result = await apiFetch<{created: boolean; username: string; role: string}>('/api/v1/admin/users/create-admin', {
        method: 'POST', body: JSON.stringify({username, displayName, email, password}),
      });
      if (!result.created || result.role !== 'PLATFORM_ADMIN') throw new Error('Unexpected result');
      setNotice(`Administrator @${result.username} created. They can sign in immediately.`);
      setUsername(''); setDisplayName(''); setEmail('');
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Unable to confirm creation. Check Manage Users before retrying.');
    } finally {
      setPassword(''); setConfirm(''); setBusy(false);
    }
  }
  return <section className="dl-section" style={{borderBottom:'none'}}>
    <div className="dl-container">
      <h1 className="dl-section-title">CREATE ADMIN</h1>
      {!allowed ? <StatusBanner kind="error" message="Only a Super Admin can create administrators." /> : <>
        <p>Create a separate Platform Admin account. Existing accounts are not promoted by this form. Share the password privately with the intended administrator.</p>
        {error && <StatusBanner kind="error" message={error} />}
        {notice && <StatusBanner kind="success" message={notice} />}
        <Card>
          <form onSubmit={create} autoComplete="off" style={{display:'grid',gap:'16px'}}>
            <Input label="USERNAME" value={username} onChange={e=>setUsername(e.target.value)} required minLength={3} maxLength={24} pattern="[A-Za-z0-9_]{3,24}" disabled={busy} />
            <Input label="DISPLAY NAME" value={displayName} onChange={e=>setDisplayName(e.target.value)} required minLength={2} maxLength={48} disabled={busy} />
            <Input label="EMAIL" type="email" value={email} onChange={e=>setEmail(e.target.value)} required maxLength={254} disabled={busy} />
            <Input label="PASSWORD" type="password" autoComplete="new-password" value={password} onChange={e=>setPassword(e.target.value)} required minLength={12} maxLength={72} disabled={busy} />
            <Input label="CONFIRM PASSWORD" type="password" autoComplete="new-password" value={confirm} onChange={e=>setConfirm(e.target.value)} required minLength={12} maxLength={72} disabled={busy} />
            <div className="dl-label">ROLE: PLATFORM_ADMIN (FIXED)</div>
            <div style={{display:'flex',gap:'8px',flexWrap:'wrap'}}>
              <Button type="submit" loading={busy} disabled={busy}>{busy?'CREATING...':'CREATE ADMIN'}</Button>
              <LinkButton to="/admin/users" variant="ghost">MANAGE USERS</LinkButton>
            </div>
          </form>
        </Card>
      </>}
    </div>
  </section>;
}
