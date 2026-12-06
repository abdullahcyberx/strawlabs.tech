import React from 'react';
import { Link } from 'react-router-dom';
import './ui.css';
import { Spinner } from './LoadingIndicator';

type Variant = 'gold' | 'ghost' | 'white';

interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: Variant;
  loading?: boolean;
}

export function Button({ variant = 'gold', className = '', children, loading = false, disabled, ...props }: ButtonProps) {
  return (
    <button className={`dl-btn dl-btn-${variant} ${className}`.trim()} {...props} disabled={disabled || loading} aria-busy={loading || props['aria-busy']}>
      {loading && <Spinner />}
      {children}
    </button>
  );
}

export function LinkButton({
  to,
  variant = 'gold',
  className = '',
  style,
  children,
}: {
  to: string;
  variant?: Variant;
  className?: string;
  style?: React.CSSProperties;
  children: React.ReactNode;
}) {
  return (
    <Link to={to} className={`dl-btn dl-btn-${variant} ${className}`.trim()} style={style}>
      {children}
    </Link>
  );
}
