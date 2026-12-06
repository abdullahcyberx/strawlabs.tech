import { LoadingIndicator } from '../components/ui/LoadingIndicator';
import { SafePageContent } from '../components/ui/SafePageContent';
import { useEffect, useState } from 'react';
import { LinkButton } from '../components/ui/Button';
import { Card } from '../components/ui/Card';
import { apiFetch } from '../lib/api';

export const SOLO_RULES = [
 'Compete individually using one account. Do not share flags, solutions, unlocked hints or accounts during the event.',
 'Attack only explicitly designated challenge targets. Do not scan, exploit or disrupt StrawLabs, its API, hosting, or other participants.',
 'Submit flags through the event page before the server-side closing time. Do not brute-force submissions.',
 'Static and dynamic points, First Blood bonuses and hint deductions follow the challenge settings. Dynamic points can change as more participants solve. Total event points cannot fall below zero.',
 'Ranking uses total points, then number of solves, then earliest last solve. Frozen rankings may be provisional until the event ends.',
 'Report challenge problems privately using the Report issue button. Do not include flags or solutions in public announcements.',
 'Organizers may disqualify accounts for rule violations. Finalized rankings are official.'
];
const DEFAULT_RULES = [{num:'01',title:'SOLO COMPETITION RULES',items:SOLO_RULES}];

export function RulesPage() {
  const [cms, setCms] = useState<{ title: string; content: string; contentFormat?: string } | null>(null);
  const [loaded, setLoaded] = useState(false);

  useEffect(() => {
    apiFetch<{ page: { title: string; content: string; contentFormat?: string } }>('/api/v1/pages/rules')
      .then((res) => setCms(res.page))
      .catch(() => {})
      .finally(() => setLoaded(true));
  }, []);

  return (
    <section className="dl-section" style={{ borderBottom: 'none' }}>
      <div className="dl-container">
        <div className="dl-label">CODE OF CONDUCT &amp; SCORING POLICY</div>
        <h1 className="dl-display-2" style={{ marginBottom: '32px' }}>
          {cms?.title?.trim() || 'RULES & GUIDELINES'}
        </h1>

        {cms?.content ? (
          <Card>
            <SafePageContent content={cms.content} format={cms.contentFormat} />
          </Card>
        ) : loaded ? (
          <div className="dl-grid dl-grid-2">
            {DEFAULT_RULES.map((sec) => (
              <Card key={sec.num}>
                <div className="dl-label" style={{ color: 'var(--color-gold)' }}>
                  SECTION {sec.num}
                </div>
                <h2 className="dl-feature-title" style={{ fontSize: '22px', margin: '8px 0 14px 0' }}>
                  {sec.title}
                </h2>
                <ul style={{ margin: 0, paddingLeft: '18px', color: 'var(--text-smoke)', fontSize: '14px' }}>
                  {sec.items.map((item) => (
                    <li key={item} style={{ marginBottom: '10px' }}>
                      {item}
                    </li>
                  ))}
                </ul>
              </Card>
            ))}
          </div>
        ) : (
          <LoadingIndicator label="Loading..." />
        )}

        <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap', marginTop: '32px' }}>
          <LinkButton to="/competitions" variant="gold">
            BROWSE COMPETITIONS
          </LinkButton>

        </div>
      </div>
    </section>
  );
}
