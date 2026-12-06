import './StrawLabsLogo.css';

export function StrawLabsMark({ size = 56, className = '' }: { size?: number; className?: string }) {
  return <img src="/brand/logo-icon.png" width={size} height={size} alt="" aria-hidden="true" className={`dl-logo-mark ${className}`.trim()} />;
}

export function StrawLabsLogo({
  size = 42,
  stacked = false,
  className = '',
}: { size?: number; stacked?: boolean; className?: string }) {
  return (
    <span className={`dl-logo ${stacked ? 'dl-logo-stacked' : ''} ${className}`.trim()}>
      <img className="dl-logo-full" src="/brand/logo-main.png" alt="StrawLabs" width={Math.round(size * 2.66)} height={size} />
      <img className="dl-logo-compact" src="/brand/logo-icon.png" alt="StrawLabs" width={size} height={size} />
    </span>
  );
}
