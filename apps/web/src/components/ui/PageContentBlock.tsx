import { LoadingIndicator } from './LoadingIndicator';
import { useEffect, useState } from 'react';
import { apiFetch, ApiClientError } from '../../lib/api';
import { Card } from './Card';
import { SafePageContent } from './SafePageContent';
import { useParams } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
interface Page { title:string; content:string; contentFormat?:string }
export function PageContentBlock({ slug, standalone=false }: { slug:string; standalone?:boolean }) {
 const {user}=useAuth();
 const viewer=user?.id??null;
 const [result,setResult]=useState<{slug:string;viewer:string|null;page:Page|null;error:string}|null>(null);
 useEffect(()=>{let active=true;const controller=new AbortController();apiFetch<{page:Page}>('/api/v1/pages/'+encodeURIComponent(slug),{signal:controller.signal}).then(r=>{if(active)setResult({slug,viewer,page:r.page,error:''});}).catch(e=>{if(active)setResult({slug,viewer,page:null,error:e instanceof ApiClientError&&e.status===404?'Page not found.':'Page temporarily unavailable.'});});return()=>{active=false;controller.abort();};},[slug,viewer]);
 if(result?.slug!==slug||result.viewer!==viewer)return standalone?<LoadingIndicator label="Loading page..." />:null;
 if(!result.page)return standalone?<section className="dl-section"><div className="dl-container">{result.error}</div></section>:null;
 return <section className="dl-section"><div className="dl-container"><Card><h2 className="dl-feature-title">{result.page.title}</h2><SafePageContent content={result.page.content} format={result.page.contentFormat}/></Card></div></section>;
}
export function CustomPage(){const {slug}=useParams();return <PageContentBlock slug={slug||''} standalone/>;}
