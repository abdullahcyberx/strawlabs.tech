import React from 'react';
import { SafeMarkdown } from './SafeMarkdown';

// Parse only in an inert template, then reconstruct a small, attribute-free React tree.
// Never insert supplied HTML into the live DOM. No scripts, CSS, forms, frames or remote resources.
const tags = new Set(['h1','h2','h3','h4','h5','h6','p','div','section','article','span','strong','b','em','i','u','s','small','br','hr','ul','ol','li','blockquote','pre','code','table','thead','tbody','tfoot','tr','td','th','caption','dl','dt','dd']);
function render(node: Node, key: string, depth: number, budget: { remaining: number }): React.ReactNode {
  if (depth > 30 || --budget.remaining < 0) return null;
  if (node.nodeType === Node.TEXT_NODE) return node.textContent;
  if (node.nodeType !== Node.ELEMENT_NODE) return null;
  const el = node as Element;
  if (el.namespaceURI !== 'http://www.w3.org/1999/xhtml') return null;
  const tag = el.localName;
  if (tag === 'img') {
    const src=el.getAttribute('src')||'';
    if(!/^\/api\/v1\/page-media\/[a-zA-Z0-9_-]{1,64}$/.test(src))return null;
    return <img key={key} className="pm-page-image" src={src} alt={(el.getAttribute('alt')||'').slice(0,120)} loading="lazy"/>;
  }
  if (!tags.has(tag)) return null;
  const props = { key };
  if (tag === 'br' || tag === 'hr') return React.createElement(tag, props);
  return React.createElement(tag, props, Array.from(el.childNodes).map((child, i) => render(child, `${key}-${i}`, depth + 1, budget)));
}
export function SafePageContent({ content, format = 'MARKDOWN' }: { content: string; format?: string }) {
  if (format !== 'HTML') return <SafeMarkdown content={content} />;
  const template = document.createElement('template');
  template.innerHTML = content.slice(0,16000);
  const budget = { remaining: 2000 };
  return <div className="solo-description" style={{overflowWrap:'anywhere',overflowX:'auto'}}>{Array.from(template.content.childNodes).map((node,i)=>render(node,String(i),0,budget))}</div>;
}
