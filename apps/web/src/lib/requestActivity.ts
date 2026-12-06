// Count concurrent requests, not a single boolean. No coupling to authentication.
let active = 0;
const listeners = new Set<() => void>();
export function subscribeActivity(listener: () => void) {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}
export function getActivity() { return active; }
function notify() { listeners.forEach(listener => listener()); }
export function beginActivity() {
  active += 1;
  notify();
  let ended = false;
  return () => {
    if (ended) return;
    ended = true;
    active -= 1;
    notify();
  };
}
