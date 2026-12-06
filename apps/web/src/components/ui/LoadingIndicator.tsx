import { useEffect, useState, useSyncExternalStore } from 'react';
import { getActivity, subscribeActivity } from '../../lib/requestActivity';
import './LoadingIndicator.css';

export function Spinner() { return <span className="dl-spinner" aria-hidden="true"/>; }
export function LoadingIndicator({ label = 'Loading...' }: { label?: string }) {
  return <div className="dl-loading-inline" role="status"><Spinner/><span>{label}</span></div>;
}
// Delayed, non-modal and non-interactive. Fast requests do not flash the indicator.
export function RequestIndicator() {
  const pending = useSyncExternalStore(subscribeActivity, getActivity, getActivity) > 0;
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    if (!pending) { setVisible(false); return; }
    const timer = window.setTimeout(() => setVisible(true), 220);
    return () => window.clearTimeout(timer);
  }, [pending]);
  if (!pending || !visible) return null;
  return <div className="dl-request-indicator" role="status"><Spinner/><span>Working...</span></div>;
}
