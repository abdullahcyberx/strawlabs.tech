import { Link } from 'react-router-dom';
import { StrawLabsWordmark } from '../ui/StrawLabsLogo';
import './layout.css';

export function Footer() {
  return (
    <footer className="dl-footer">
      <div className="dl-container">
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: '24px',
            paddingBottom: '24px',
            borderBottom: '1px solid var(--border-hairline)',
          }}
        >
          <div>
            <Link to="/" className="dl-brand-footer" aria-label="StrawLabs Home">
              <StrawLabsWordmark className="dl-brand-wordmark dl-brand-wordmark-footer" />
            </Link>
            <div className="dl-label">WHERE CURIOSITY MEETS EXPLOITATION</div>
          </div>

          <div style={{ display: 'flex', gap: '24px', flexWrap: 'wrap', fontSize: '12px', letterSpacing: '0.96px' }}>
            <Link to="/">HOME</Link>
            <Link to="/competitions">COMPETITIONS</Link>
            <Link to="/leaderboard">LEADERBOARD</Link>
            <Link to="/about">ABOUT</Link>
            <Link to="/rules">RULES</Link>
            <Link to="/faq">FAQ</Link>
            <Link to="/contact">CONTACT</Link>
          </div>
        </div>


      </div>
    </footer>
  );
}
