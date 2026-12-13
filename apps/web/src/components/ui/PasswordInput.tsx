import React, { useId, useState } from 'react';
import './ui.css';
import './password-input.css';
import { estimatePasswordStrength } from './passwordStrength';

type Props = Omit<React.InputHTMLAttributes<HTMLInputElement>, 'type' | 'value'> & {
  label: string;
  value: string;
  error?: string;
  showStrength?: boolean;
};

export function PasswordInput({ label, value, error, showStrength = false, id, ...props }: Props) {
  const generated = useId();
  const inputId = id ?? generated;
  const [visible, setVisible] = useState(false);
  const strength = estimatePasswordStrength(value);
  const tooLong = showStrength && new TextEncoder().encode(value).length > 72;
  const describedBy = [showStrength ? `${inputId}-help` : '', error || tooLong ? `${inputId}-error` : ''].filter(Boolean).join(' ');
  return (
    <div className="dl-field">
      <label htmlFor={inputId} className="dl-label">{label}</label>
      <div className="dl-password-wrap">
        <input {...props} id={inputId} className="dl-input" type={visible ? 'text' : 'password'} value={value}
          spellCheck={false} autoCapitalize="none" aria-invalid={Boolean(error || tooLong)} aria-describedby={describedBy || undefined} />
        <button type="button" className="dl-password-toggle" aria-controls={inputId}
          aria-label={visible ? 'Hide password' : 'Show password'} onClick={() => setVisible(v => !v)}>
          {visible ? 'Hide' : 'Show'}
        </button>
      </div>
      {showStrength && <div id={`${inputId}-help`} className="dl-password-help">
        <span>At least 8 characters. No capital letters, numbers or symbols required.</span>
        {value.length > 0 && <div className={`dl-password-strength dl-password-strength-${strength.level}`}>
          <div className="dl-password-meter" aria-hidden="true">
            {[1, 2, 3].map(n => <span key={n} className={n <= strength.level ? 'filled' : ''} />)}
          </div>
          <span role="status">Estimated strength: {strength.label}. {strength.tip}</span>
        </div>}
      </div>}
      {(error || tooLong) && <span id={`${inputId}-error`} role="alert" className="dl-field-error">{tooLong ? 'Password is too long (maximum 72 UTF-8 bytes).' : error}</span>}
    </div>
  );
}
