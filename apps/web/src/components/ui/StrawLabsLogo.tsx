import './StrawLabsLogo.css';

export function StrawLabsMark({ size = 56, className = '' }: { size?: number; className?: string }) {
  return <img src="/brand/logo-icon.png?v=hat1" width={size} height={size} alt="" aria-hidden="true" className={`dl-logo-mark ${className}`.trim()} />;
}

export function StrawLabsLogo({
  size = 42,
  stacked = false,
  className = '',
}: { size?: number; stacked?: boolean; className?: string }) {
  return (
    <span className={`dl-logo ${stacked ? 'dl-logo-stacked' : ''} ${className}`.trim()}>
      <img className="dl-logo-full" src="/brand/logo-main.png?v=hat1" alt="StrawLabs" width={Math.round(size * 2.74)} height={size} />
      <img className="dl-logo-compact" src="/brand/logo-icon.png?v=hat1" alt="StrawLabs" width={size} height={size} />
    </span>
  );
}

export function StrawLabsWordmark({ className = '' }: { className?: string }) {
  return (
    <span className={`dl-wordmark dl-wordmark-brand ${className}`.trim()} aria-label="StrawLabs">
      <span className="dl-wordmark-straw">STRAW</span>
      <span className="dl-wordmark-labs">LABS</span>
    </span>
  );
}
