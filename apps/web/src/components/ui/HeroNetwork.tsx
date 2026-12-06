import './HeroNetwork.css';

// Decorative, self-contained SVG. No remote assets, canvas loop or fake telemetry.
const nodes = [ [210,40], [354,120], [354,290], [210,370], [66,290], [66,120] ];
export function HeroNetwork() {
  return <svg className="dl-hero-network" viewBox="0 0 420 410" fill="none" aria-hidden="true" focusable="false">
    <defs>
      <radialGradient id="dl-net-glow"><stop stopColor="#ff7a18" stopOpacity=".16"/><stop offset="1" stopColor="#ff7a18" stopOpacity="0"/></radialGradient>
      <linearGradient id="dl-net-core" x1="160" y1="140" x2="270" y2="270" gradientUnits="userSpaceOnUse"><stop stopColor="#ffb36b"/><stop offset="1" stopColor="#ed3940"/></linearGradient>
    </defs>
    <circle cx="210" cy="205" r="178" fill="url(#dl-net-glow)"/>
    <g stroke="#ff8a39" strokeOpacity=".17">
      <circle cx="210" cy="205" r="165"/><circle cx="210" cy="205" r="139" strokeDasharray="1 8"/><circle cx="210" cy="205" r="99"/>
      <path d="M210 40 354 120 354 290 210 370 66 290 66 120Z M210 40V370 M66 120 354 290 M354 120 66 290"/>
    </g>
    <g className="dl-net-orbit" strokeLinecap="round">
      <circle cx="210" cy="205" r="165" stroke="#ff8a39" strokeWidth="2" strokeDasharray="92 945"/>
      <circle cx="210" cy="205" r="139" stroke="#ffb36b" strokeWidth="2" strokeDasharray="3 870"/>
      <circle cx="210" cy="40" r="4" fill="#ffb36b"/>
    </g>
    <g className="dl-net-orbit dl-net-orbit-reverse" stroke="#ed3940" strokeWidth="2" strokeLinecap="round">
      <circle cx="210" cy="205" r="119" strokeDasharray="48 700"/>
      <circle cx="210" cy="324" r="3" fill="#ed3940" stroke="none"/>
    </g>
    {nodes.map(([x,y],i)=><g key={i}><circle cx={x} cy={y} r="10" fill="#110d12" stroke="#ff8a39" strokeOpacity=".4"/><circle className={`dl-net-node dl-net-node-${i%3}`} cx={x} cy={y} r="3" fill="#ff9a4e"/></g>)}
    <g className="dl-net-core">
      <path d="M210 133 267 154V203C267 243 238 263 210 278 182 263 153 243 153 203V154Z" fill="#171015" fillOpacity=".96" stroke="url(#dl-net-core)" strokeWidth="2"/>
      <path d="M210 146 255 163V203C255 235 234 252 210 265 186 252 165 235 165 203V163Z" stroke="#ff8a39" strokeOpacity=".22"/>
      <path d="m195 189-13 14 13 14m30-28 13 14-13 14m-9-34-12 40" stroke="url(#dl-net-core)" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round"/>
    </g>
  </svg>;
}
