import { LoadingIndicator } from '../components/ui/LoadingIndicator';
import { SoloEventCards } from '../components/SoloEvents';
import { useEffect, useState } from 'react';
import { LinkButton } from '../components/ui/Button';
import { Card } from '../components/ui/Card';
import { AkatsukiCloud } from '../components/ui/AkatsukiCloud';
import { Sharingan } from '../components/ui/Sharingan';
import { StatusBanner } from '../components/ui/StatusBanner';
import { useAuth } from '../context/AuthContext';
import { apiFetch } from '../lib/api';
import './LandingPage.css';

interface OverviewResponse {
  stats: {
    activeParticipants: number;
    registeredTeams: number;
    publishedChallenges: number;
    openCompetitions: number;
  };
  upcomingCompetitions: Array<{
    id: string;
    slug: string;
    title: string;
    status: string;
    participationMode: string;
    scoringMode: string;
    startsAt: string;
    endsAt: string;
  }>;
  featuredChallenges: Array<{
    id: string;
    slug: string;
    title: string;
    difficulty: string;
    points: number;
    categories: string[];
  }>;
}

export function LandingPage() {
  const { user } = useAuth();
  const [overview, setOverview] = useState<OverviewResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    apiFetch<OverviewResponse>('/api/v1/public/overview')
      .then((data) => {
        if (active) setOverview(data);
      })
      .catch(() => {
        if (active) setError('Unable to reach StrawLabs API telemetry.');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, []);

  const statItems = [
    { label: 'ACTIVE PARTICIPANTS', value: overview?.stats.activeParticipants ?? 0 },
    { label: 'PUBLISHED CHALLENGES', value: overview?.stats.publishedChallenges ?? 0 },
  ];

  return (
    <>
      <section className="dl-landing-hero">
        <div className="dl-landing-hero-clouds" aria-hidden="true">
          <AkatsukiCloud size={340} className="dl-landing-cloud dl-cloud-a" />
          <AkatsukiCloud size={230} className="dl-landing-cloud dl-cloud-b" />
          <AkatsukiCloud size={180} className="dl-landing-cloud dl-cloud-c" />
        </div>

        <div className="dl-container dl-landing-hero-inner">
          <div className="dl-landing-hero-copy">
            <h1 className="dl-landing-hero-title">
              <span className="dl-wordmark">
                <span className="dl-wordmark-straw">STRAW</span>
                <span className="dl-wordmark-labs">LABS</span>
              </span>
            </h1>

            <p className="dl-landing-lede">
              Compete in real-time cybersecurity challenges with instant, reliable flag verification and live individual rankings.
            </p>

            <div className="dl-landing-actions">
              {user ? (
                <LinkButton to="/dashboard" variant="gold">
                  ENTER DASHBOARD
                </LinkButton>
              ) : (
                <>
                  <LinkButton to="/register" variant="gold" style={{ fontWeight: 800, letterSpacing: '1.2px' }}>
                    CREATE ACCOUNT
                  </LinkButton>
                  <LinkButton to="/login" variant="ghost">
                    OPERATOR LOGIN
                  </LinkButton>
                </>
              )}
            </div>

            <div className="dl-landing-meta">
              <span className="dl-landing-meta-strong">
                <span className="dl-landing-dot" /> REGISTRATION OPEN
              </span>
            </div>
          </div>

          <div className="dl-landing-emblem" aria-hidden="true">
            <Sharingan className="dl-landing-sharingan" />
          </div>
        </div>

        <div className="dl-landing-scroll">SCROLL TO ENTER THE ARENA</div>
      </section>

      <section className="dl-section dl-landing-section">
        <div className="dl-container">
          <div className="dl-landing-section-head">
            <div>
              <div className="dl-label dl-label-strong">LIVE PLATFORM TELEMETRY</div>
              <h2 className="dl-landing-subtitle">
                WHERE <span className="dl-accent-red">CURIOSITY</span> MEETS{' '}
                <span className="dl-accent-gold">EXPLOITATION</span>
              </h2>
            </div>
            <span className="dl-landing-stamp">REAL-TIME</span>
          </div>

          {error && <StatusBanner kind="error" message={error} />}

          <div className="dl-grid dl-grid-2">
            {statItems.map((item) => (
              <Card key={item.label} className="dl-landing-stat">
                <div className="dl-label">{item.label}</div>
                <div className="dl-landing-stat-value">{loading ? <LoadingIndicator label="Loading..." /> : item.value}</div>
                <div className="dl-landing-stat-line" />
              </Card>
            ))}
          </div>
        </div>
      </section>

      <section id="competitions" className="dl-section dl-landing-section">
        <div className="dl-container">
          <div className="dl-landing-section-head">
            <div>
              <div className="dl-label dl-label-strong">COMPETITION SCHEDULE</div>
              <h2 className="dl-section-title">UPCOMING &amp; <span className="dl-accent-red">LIVE</span> EVENTS</h2>
            </div>
            <span className="dl-landing-stamp">BINGO BOOK</span>
          </div>

          <SoloEventCards />
        </div>
      </section>

      <section className="dl-landing-cta">
        <div className="dl-container">
          <div className="dl-landing-cta-inner">
            <div>
              <div className="dl-label dl-label-strong">THE FINAL SEAL</div>
              <h2 className="dl-section-title" style={{ marginTop: '8px' }}>
                READY TO ENTER THE <span className="dl-accent-gold">ARENA?</span>
              </h2>
              <p className="dl-landing-cta-copy">
                <strong>Build your <span className="dl-glow-red">team</span>, inspect{' '}
                <span className="dl-glow-gold">verified artifacts</span>, and climb the{' '}
                <span className="dl-glow-red">live leaderboard</span>.</strong>{' '}
                <strong>The next challenge is already waiting.</strong>
              </p>
            </div>
            <div className="dl-landing-actions">
              {user ? (
                <LinkButton to="/dashboard" variant="gold">
                  ENTER DASHBOARD
                </LinkButton>
              ) : (
                <>
                  <LinkButton to="/register" variant="gold" style={{ fontWeight: 800, letterSpacing: '1.2px' }}>
                    CREATE ACCOUNT
                  </LinkButton>
                  <LinkButton to="/login" variant="ghost">
                    OPERATOR LOGIN
                  </LinkButton>
                </>
              )}
            </div>
          </div>
        </div>
      </section>
    </>
  );
}

