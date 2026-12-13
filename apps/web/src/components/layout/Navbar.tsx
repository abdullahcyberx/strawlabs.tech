import { useCallback, useEffect, useRef, useState } from 'react';
import { Link, NavLink, useLocation, useNavigate } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import { apiFetch } from '../../lib/api';
import { StrawLabsWordmark } from '../ui/StrawLabsLogo';
import './layout.css';
import { Spinner } from '../ui/LoadingIndicator';

export function Navbar() {
  const [open, setOpen] = useState(false);
  const [loggingOut, setLoggingOut] = useState(false);
  const logoutInFlight = useRef(false);
  const [unread, setUnread] = useState(0);
  const [customPages,setCustomPages]=useState<{slug:string;title:string}[]>([]);
  const { user, logout } = useAuth();
  const navigate = useNavigate(), location = useLocation();
  const dialog = useRef<HTMLDialogElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const has = (p:string) => user?.permissions.includes(p) === true;
  const staff = user?.roles.some(r => ['SUPER_ADMIN','PLATFORM_ADMIN'].includes(r)) === true;
  const adminLinks: [string,string][] = [];
  if (staff && has('audit:logs:read') && has('user:manage')) adminLinks.push(['/admin','Admin Overview']);
  if (staff && has('competition:manage')) adminLinks.push(['/admin/competitions','Manage CTF Events']);
  if (has('challenge:create')) adminLinks.push(['/admin/challenges','Manage Practice Challenges']);
  if (has('user:manage')) adminLinks.push(['/admin/users','User Management']);
  if (user?.roles.includes('SUPER_ADMIN') && has('user:manage')) adminLinks.push(['/admin/recovery','Recovery Requests']);
  if (has('audit:logs:read')) adminLinks.push(['/admin/audit-logs','Audit Logs']);
  if (has('platform:settings:manage')) adminLinks.push(['/admin/settings','Platform Settings']);
  if (staff) adminLinks.push(['/admin/pages','Manage Pages']);
  useEffect(()=>{let active=true;setCustomPages([]);apiFetch<{pages:{slug:string;title:string}[]}>('/api/v1/pages').then(r=>{if(active)setCustomPages(r.pages);}).catch(()=>{});return()=>{active=false;};},[user?.id,location.key]);
  const loadUnread = useCallback(async () => {
    if (!user) { setUnread(0); return; }
    try { const r = await apiFetch<{unreadCount:number}>('/api/v1/notifications?limit=1'); setUnread(r.unreadCount || 0); } catch { /* non-blocking */ }
  }, [user]);
  useEffect(() => { void loadUnread(); window.addEventListener('focus',loadUnread); return () => window.removeEventListener('focus',loadUnread); }, [loadUnread]);
  useEffect(() => { setOpen(false); }, [location.key,user?.id]);
  useEffect(() => {
    const d=dialog.current; if(!d)return;
    if(open && !d.open)d.showModal();
    if(!open && d.open)d.close();
    if(!open)return;
    const old=document.body.style.overflow; document.body.style.overflow='hidden';
    return ()=>{document.body.style.overflow=old;if(d.open)d.close();};
  },[open]);
  async function signOut(){if(logoutInFlight.current)return;logoutInFlight.current=true;setLoggingOut(true);try{await logout();setOpen(false);navigate('/');}catch{setOpen(false);navigate('/');window.alert('Logout could not be confirmed. Close this browser session on shared devices.');}finally{logoutInFlight.current=false;setLoggingOut(false);}}
  const links: [string,string][] = [['/','Home'],['/competitions','Competitions'],['/challenges','Practice Challenges'],['/leaderboard','Scoreboard'],['/rules','Competition Rules'],...customPages.map(p=>['/pages/'+p.slug,p.title] as [string,string])];
  const account: [string,string][] = user ? [['/dashboard','Dashboard'],['/notifications',`Notifications${unread?` (${unread})`:''}`],['/users/'+encodeURIComponent(user.username),'Profile']] : [['/login','Login'],['/register','Register'],['/forgot-password','Forgot Password']];
  const renderLinks=(items:[string,string][])=>items.map(([to,label])=><NavLink key={to} end={to==='/'||to==='/admin'} to={to} className="dl-drawer-link" onClick={()=>setOpen(false)}>{label}</NavLink>);
  return <>
    <header className="dl-nav"><div className="dl-nav-inner">
      <button ref={trigger} type="button" className="dl-menu-btn" aria-label="Open navigation menu" aria-expanded={open} aria-controls="strawlabs-menu" onClick={()=>setOpen(true)}><svg width="20" height="14" viewBox="0 0 20 14" fill="none" aria-hidden="true"><path d="M0 1h20M0 7h20M0 13h20" stroke="currentColor" strokeWidth="1.5"/></svg><span>MENU</span></button>
      <Link to="/" className="dl-brand" aria-label="StrawLabs Home"><StrawLabsWordmark className="dl-brand-wordmark" /></Link>
      <nav className="dl-nav-actions" aria-label="Primary actions"><NavLink to="/competitions" className="dl-hide-mobile">EVENTS</NavLink><NavLink to="/challenges">CHALLENGES</NavLink><NavLink to="/leaderboard">SCOREBOARD</NavLink>{user?<><NavLink to="/dashboard" className="dl-hide-mobile">DASHBOARD</NavLink><NavLink to="/notifications" className="dl-hide-mobile">ALERTS{unread?` (${unread})`:''}</NavLink><button type="button" className="dl-menu-btn dl-nav-logout" disabled={loggingOut} aria-busy={loggingOut} onClick={()=>void signOut()}>{loggingOut?<><Spinner/> SIGNING OUT...</>:'LOGOUT'}</button></>:<><Link to="/login">LOGIN</Link><Link to="/register">REGISTER</Link></>}</nav>
    </div></header>
    <dialog ref={dialog} id="strawlabs-menu" className="dl-drawer dl-drawer-dialog" aria-label="Navigation menu" onCancel={e=>{e.preventDefault();setOpen(false);}} onClose={()=>{setOpen(false);trigger.current?.focus();}} onClick={e=>{if(e.target===e.currentTarget){const r=e.currentTarget.getBoundingClientRect();if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)setOpen(false);}}}>
      <div className="dl-drawer-head"><Link to="/" aria-label="StrawLabs home" onClick={()=>setOpen(false)}><StrawLabsWordmark className="dl-brand-wordmark dl-brand-wordmark-drawer" /></Link><button type="button" className="dl-menu-btn dl-drawer-close" onClick={()=>setOpen(false)} aria-label="Close navigation menu">CLOSE <span className="dl-drawer-close-x" aria-hidden="true">×</span></button></div>
      <nav className="dl-drawer-links" aria-label="All navigation"><span className="dl-label">EXPLORE</span>{renderLinks(links)}<span className="dl-label">{user?user.username:'ACCOUNT'}</span>{renderLinks(account)}{adminLinks.length>0&&<><span className="dl-label">ADMINISTRATION</span>{renderLinks(adminLinks)}</>}{user&&<button type="button" className="dl-drawer-link dl-drawer-logout" disabled={loggingOut} aria-busy={loggingOut} onClick={()=>void signOut()}>{loggingOut?<><Spinner/> Signing out...</>:'Log out'}</button>}</nav>
      <div className="dl-label dl-drawer-end">WHERE CURIOSITY MEETS EXPLOITATION</div>
    </dialog>
  </>;
}
