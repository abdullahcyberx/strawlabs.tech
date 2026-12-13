// Local, advisory estimate; not an entropy calculation or a breached-password check.
export function estimatePasswordStrength(value: string): { level: number; label: string; tip: string } {
  const length = Array.from(value).length;
  const normalized = value.toLowerCase();
  const obvious = /password|qwerty|123456|letmein|strawlabs|abcdef/.test(normalized) || /^(.)\1+$/u.test(normalized) || /^(.{1,4})\1+$/u.test(normalized) || new Set(normalized).size < 4;
  if (length < 8 || obvious) return { level: 1, label: 'Weak', tip: 'Try a longer, less predictable password.' };
  if (length < 15) return { level: 2, label: 'Fair', tip: 'A longer unique passphrase is better.' };
  return { level: 3, label: 'Stronger', tip: 'Use a unique password you do not reuse.' };
}
