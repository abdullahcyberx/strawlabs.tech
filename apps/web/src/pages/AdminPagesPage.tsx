import { LoadingIndicator } from '../components/ui/LoadingIndicator';
import { useCallback, useEffect, useState } from 'react';
import { SafePageContent } from '../components/ui/SafePageContent';
import { Button } from '../components/ui/Button';
import { Card } from '../components/ui/Card';
import { Input } from '../components/ui/Input';
import { StatusBanner } from '../components/ui/StatusBanner';
import { useAuth } from '../context/AuthContext';
import { ApiClientError, apiFetch } from '../lib/api';

interface SitePageItem {
  id: string;
  slug: string;
  title: string;
  isPublished: boolean;
  sortOrder: number;
  updatedAt: string;
  contentFormat?: string;
  hidden?: boolean;
  requiresAuth?: boolean;
  updatedBy?: { username: string } | null;
}

const EMPTY_FORM = { id: '', slug: '', title: '', content: '', contentFormat: 'MARKDOWN', isPublished: false, sortOrder: 0, hidden:true, requiresAuth:false };

import { AdminMedia } from '../components/PlatformManagement';

export function AdminPagesPage() {
  const { user } = useAuth();
  const canManage = Boolean(user?.roles.some(r=>r==='SUPER_ADMIN'||r==='PLATFORM_ADMIN'));
  const [pages, setPages] = useState<SitePageItem[]>([]);
  const [query,setQuery]=useState('');
  const [status,setStatus]=useState('ALL');
  const visiblePages=pages.filter(p=>(status==='ALL'||p.isPublished===(status==='PUBLISHED'))&&`${p.slug} ${p.title}`.toLowerCase().includes(query.trim().toLowerCase()));
  const [form, setForm] = useState(EMPTY_FORM);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!canManage) { setLoading(false); return; }
    setLoading(true);
    setError(null);
    try {
      const res = await apiFetch<{ pages: SitePageItem[] }>('/api/v1/admin/pages');
      setPages(res.pages);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Unable to load pages');
    } finally {
      setLoading(false);
    }
  }, [canManage]);

  useEffect(() => { void load(); }, [load]);

  async function openPage(id: string) {
    setBusy(true); setError(null); setNotice(null);
    try {
      const res = await apiFetch<{ page: SitePageItem & { content: string } }>(`/api/v1/admin/pages/${id}`);
      setForm({
        id: res.page.id,
        slug: res.page.slug,
        title: res.page.title,
        content: res.page.content,
        contentFormat: res.page.contentFormat||'MARKDOWN',
        isPublished: res.page.isPublished,
        hidden:res.page.hidden??true,requiresAuth:res.page.requiresAuth??false,
        sortOrder: res.page.sortOrder,
      });
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Unable to load page');
    } finally { setBusy(false); }
  }

  async function savePage(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true); setError(null); setNotice(null);
    try {
      if (form.id) {
        await apiFetch(`/api/v1/admin/pages/${form.id}`, {
          method: 'PATCH',
          body: JSON.stringify({ title: form.title, content: form.content, contentFormat: form.contentFormat, isPublished: form.isPublished, hidden:form.hidden, requiresAuth:form.requiresAuth, sortOrder: Number(form.sortOrder) }),
        });
        setNotice('Page updated.');
      } else {
        await apiFetch('/api/v1/admin/pages', {
          method: 'POST',
          body: JSON.stringify({ slug: form.slug, title: form.title, content: form.content, contentFormat: form.contentFormat, isPublished: form.isPublished, hidden:form.hidden, requiresAuth:form.requiresAuth, sortOrder: Number(form.sortOrder) }),
        });
        setNotice('Page created.');
      }
      setForm(EMPTY_FORM);
      await load();
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Failed to save page');
    } finally { setBusy(false); }
  }

  async function deletePage() {
    if (!form.id) return;
    if (!window.confirm(`Delete page "${form.slug}"?`)) return;
    setBusy(true); setError(null); setNotice(null);
    try {
      await apiFetch(`/api/v1/admin/pages/${form.id}`, { method: 'DELETE' });
      setNotice('Page deleted.');
      setForm(EMPTY_FORM);
      await load();
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Failed to delete page');
    } finally { setBusy(false); }
  }

  if (!canManage) {
    return (
      <section className="dl-section" style={{ borderBottom: 'none' }}>
        <div className="dl-container"><StatusBanner kind="error" message="You do not have permission to manage pages." /></div>
      </section>
    );
  }

  return (
    <section className="dl-section" style={{ borderBottom: 'none' }}>
      <div className="dl-container">
        <div className="dl-label">PLATFORM CONTENT</div>
        <h1 className="dl-section-title" style={{ marginBottom: '24px' }}>MANAGE PAGES</h1>
        {error && <StatusBanner kind="error" message={error} />}
        {notice && <StatusBanner kind="success" message={notice} />}

        <div className="dl-grid dl-grid-2" style={{ alignItems: 'start' }}>
          <Card>
            <h2 className="dl-feature-title" style={{ fontSize: '20px', marginBottom: '12px' }}>PAGES</h2><p>Built-in content: about, rules, faq. Optional content blocks: home, dashboard, events, challenges, scoreboard, contact. Other slugs appear at /pages/your-slug. Functional controls and security are not replaceable with HTML.</p>
            <Input label="SEARCH PAGES" value={query} onChange={e=>setQuery(e.target.value)} /><label className="dl-label">STATUS<select className="dl-input" value={status} onChange={e=>setStatus(e.target.value)}><option>ALL</option><option>PUBLISHED</option><option>DRAFT</option></select></label>
            {loading ? <LoadingIndicator label="Loading..." /> : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                {visiblePages.map((p) => (
                  <button key={p.id} type="button" className="dl-badge" onClick={() => void openPage(p.id)} style={{ cursor: 'pointer', textAlign: 'left', justifyContent: 'space-between', display: 'flex', gap: '8px' }}>
                    <span>{p.slug} — {p.title} · {p.contentFormat||'MARKDOWN'}</span>
                    <span>{p.isPublished ? 'PUBLISHED' : 'DRAFT'}{p.requiresAuth?' · LOGIN REQUIRED':''}{p.hidden?' · HIDDEN':''}</span>
                  </button>
                ))}
                {pages.length>0&&visiblePages.length===0&&<div className="dl-label">No matching pages.</div>}
                {pages.length === 0 && <div className="dl-label">No pages yet. Create rules/about/faq.</div>}
                <Button type="button" variant="ghost" onClick={() => setForm(EMPTY_FORM)}>NEW PAGE</Button>{['home','dashboard','events','challenges','scoreboard','contact'].filter(slug=>!pages.some(p=>p.slug===slug)).map(slug=><Button key={slug} type="button" variant="ghost" onClick={()=>setForm({...EMPTY_FORM,slug,title:slug.charAt(0).toUpperCase()+slug.slice(1)})}>ADD {slug.toUpperCase()} CONTENT</Button>)}
              </div>
            )}
          </Card>

          <div><AdminMedia insert={markup=>{if(form.contentFormat!=='HTML'){setError('Select HTML format before inserting an image. Existing Markdown is not converted automatically.');return;}if(form.content.length+markup.length+1>16000){setError('Page content limit reached.');return;}setForm(old=>({...old,content:old.content+'\n'+markup}));}}/><Card>
            <h2 className="dl-feature-title" style={{ fontSize: '20px', marginBottom: '12px' }}>{form.id ? 'EDIT PAGE' : 'CREATE PAGE'}</h2>
            <form onSubmit={savePage} style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
              <Input label="SLUG (e.g. rules, about, faq)" value={form.slug} onChange={(e) => setForm({ ...form, slug: e.target.value })} disabled={Boolean(form.id)} />
              {form.id&&form.isPublished&&<a href={'/pages/'+form.slug} target="_blank" rel="noopener noreferrer">OPEN PUBLISHED PAGE</a>}
              <Input label="TITLE" value={form.title} onChange={(e) => setForm({ ...form, title: e.target.value })} />
              <div className="dl-field">
                <label className="dl-label">CONTENT FORMAT<select className="dl-input" value={form.contentFormat} onChange={e=>setForm({...form,contentFormat:e.target.value})}><option value="MARKDOWN">Markdown</option><option value="HTML">HTML code (safe content)</option></select></label><p>HTML supports headings, paragraphs, lists, tables and code. Images from the public media library are supported. Scripts, styles, external images and form controls are not rendered.</p>
                <textarea className="dl-input" style={{ minHeight: '260px', fontFamily: 'monospace' }} value={form.content} maxLength={16000} onChange={(e) => setForm({ ...form, content: e.target.value })} />
              </div>
              <h3 className="dl-feature-title">LIVE PREVIEW</h3><Card><SafePageContent content={form.content} format={form.contentFormat}/></Card><Input label="SORT ORDER" type="number" value={String(form.sortOrder)} onChange={(e) => setForm({ ...form, sortOrder: Number(e.target.value || 0) })} />
              <label style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
                <input type="checkbox" checked={form.isPublished} onChange={(e) => setForm({ ...form, isPublished: e.target.checked })} />
                <span className="dl-label" style={{ color: 'var(--color-white)' }}>PUBLISHED</span>
              </label>
              {!['about','rules','faq','contact','home','dashboard','events','challenges','scoreboard'].includes(form.slug)&&<><label><input type="checkbox" checked={form.hidden} onChange={e=>setForm({...form,hidden:e.target.checked})}/> Hidden from navigation (direct link still works)</label><label><input type="checkbox" checked={form.requiresAuth} onChange={e=>setForm({...form,requiresAuth:e.target.checked})}/> Require login to view</label></>}
              <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
                <Button type="submit" variant="gold" loading={busy} disabled={busy}>{busy ? 'SAVING...' : 'SAVE PAGE'}</Button>
                {form.id && <Button type="button" variant="ghost" disabled={busy} onClick={() => void deletePage()}>DELETE</Button>}
              </div>
            </form>
          </Card></div>
        </div>
      </div>
    </section>
  );
}
