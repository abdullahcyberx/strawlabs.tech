import { LoadingIndicator } from './ui/LoadingIndicator';
import { useEffect, useState } from 'react';
import { LinkButton } from './ui/Button';
import { Card } from './ui/Card';
import { StatusBanner } from './ui/StatusBanner';
import { useAuth } from '../context/AuthContext';
import { apiFetch } from '../lib/api';
import './SoloEvents.css';

export interface SoloEvent {
  id: string; slug: string; title: string; description: string; startsAt: string; endsAt: string;
  freezeAt: string | null; state: 'DRAFT'|'PUBLISHED'|'CANCELLED'; phase: 'DRAFT'|'UPCOMING'|'LIVE'|'ENDED'|'CANCELLED';
  registrationOpen: boolean; canRegister: boolean; registered: boolean; participantCount: number;
}
export interface EventClock { serverNow: string; received: number }
export function pkt(value: string) {
  return new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Karachi',dateStyle:'medium',timeStyle:'short'}).format(new Date(value))+' PKT';
}
export function eventPhase(e: SoloEvent, now: number): SoloEvent['phase'] {
  return e.state==='DRAFT'?'DRAFT':e.state==='CANCELLED'?'CANCELLED':now<Date.parse(e.startsAt)?'UPCOMING':now<Date.parse(e.endsAt)?'LIVE':'ENDED';
}
export function useServerClock(clock: EventClock | null) {
  const [tick,setTick]=useState(0);
  useEffect(()=>{const timer=window.setInterval(()=>setTick(n=>n+1),1000);return ()=>window.clearInterval(timer);},[]);
  // Use monotonic elapsed time; clock changes do not jump the countdown.
  void tick;
  return clock ? Date.parse(clock.serverNow)+Math.max(0,performance.now()-clock.received) : 0;
}
export function useSoloList() {
  const {user}=useAuth();
  const [data,setData]=useState<{events:SoloEvent[];clock:EventClock}|null>(null);
  const [error,setError]=useState('');
  useEffect(()=>{
    let active=true, pending=false;const controller=new AbortController();setData(null);
    async function load(){if(pending)return;pending=true;try{const d=await apiFetch<{events:SoloEvent[];serverNow:string}>('/api/v1/solo/events',{signal:controller.signal});if(active){setData({events:d.events,clock:{serverNow:d.serverNow,received:performance.now()}});setError('');}}catch{if(active)setError('Event schedule temporarily unavailable.');}finally{pending=false;}}
    void load();const timer=window.setInterval(()=>{if(!document.hidden)void load();},60000);
    const visible=()=>{if(!document.hidden)void load();};document.addEventListener('visibilitychange',visible);
    return ()=>{active=false;controller.abort();window.clearInterval(timer);document.removeEventListener('visibilitychange',visible);};
  },[user?.id]);
  return {data,error};
}
export function SoloCountdown({event,clock,link=true}:{event:SoloEvent;clock:EventClock;link?:boolean}) {
  const now=useServerClock(clock), phase=eventPhase(event,now);
  const seconds=Math.max(0,Math.ceil(((phase==='UPCOMING'?Date.parse(event.startsAt):Date.parse(event.endsAt))-now)/1000));
  const units=[['DAYS',Math.floor(seconds/86400)],['HOURS',Math.floor(seconds/3600)%24],['MINUTES',Math.floor(seconds/60)%60],['SECONDS',seconds%60]] as const;
  return <Card className="solo-countdown">
    <div className="solo-row"><span className="dl-label">SOLO CTF / {phase}</span><span className="dl-badge dl-badge-gold">{phase==='UPCOMING'?(event.registrationOpen?'REGISTRATION OPEN':'REGISTRATION CLOSED'):phase}</span></div>
    <h2 className="dl-section-title solo-event-title">{event.title}</h2>
    {(phase==='UPCOMING'||phase==='LIVE')&&<><div className="dl-label">{phase==='UPCOMING'?'THE CHALLENGE BEGINS IN':'TIME REMAINING'}</div><div className="solo-clock" role="timer" aria-live="off">{units.map(([label,n])=><div key={label}><strong>{String(n).padStart(2,'0')}</strong><span>{label}</span></div>)}</div></>}
    <div className="solo-meta">{pkt(event.startsAt)} — {pkt(event.endsAt)}<br/>{event.participantCount} registered · Individual competition</div>
    {link&&<LinkButton to={'/competitions/'+event.slug}>{phase==='ENDED'?'VIEW RESULTS':event.registered?'VIEW EVENT':phase==='UPCOMING'&&event.registrationOpen?'REGISTER FOR EVENT':'VIEW EVENT'}</LinkButton>}
  </Card>;
}
export function SoloEventCards({all=false}:{all?:boolean}) {
  const {data,error}=useSoloList();
  if(error&&!data)return <StatusBanner kind="info" message={error}/>;
  if(!data)return <LoadingIndicator label="Loading event schedule..." />;
  const now=Date.parse(data.clock.serverNow);
  const events=all?data.events:data.events.filter(e=>['UPCOMING','LIVE'].includes(eventPhase(e,now))).sort((a,b)=>Date.parse(a.startsAt)-Date.parse(b.startsAt)).slice(0,1);
  return events.length?<div className="solo-stack">{error&&<StatusBanner kind="info" message={error}/>} {events.map(e=><SoloCountdown key={e.id} event={e} clock={data.clock}/>)}</div>:<Card><div className="dl-label">NO UPCOMING CTF EVENTS</div><p>New events will appear here when published.</p></Card>;
}
