import { useEffect, useState } from 'react';
import { ArrowRight, BookOpen, CalendarDays, ChevronRight, Coins, FileText, RefreshCw, WifiOff } from 'lucide-react';
import { Link } from 'react-router-dom';
import { KpiCard, ProgressTrack, SectionHeading } from '../components/DesignSystem.jsx';
import { getLocalStudySummary } from '../lib/studyStore.js';
import { loadBravoWallet } from '../lib/studySync.js';

function formatMinutes(seconds = 0) {
  const total = Math.floor(Number(seconds) / 60);
  return `${Math.floor(total / 60)}h ${total % 60}m`;
}

const events = [
  { icon: CalendarDays, title: 'Weekly Arena', detail: 'Registration closes Sunday · 18:00', tone: 'status-active' },
  { icon: BookOpen, title: 'Study goal', detail: `${formatMinutes(1800)} focused time this week`, tone: 'coming-pill' },
  { icon: FileText, title: 'New material', detail: 'Biology · Cell structure PDF', tone: 'status-pending' },
];

export default function StudentOverview({ userId }) {
  const [summary, setSummary] = useState(null);
  const [wallet, setWallet] = useState(null);
  const [busy, setBusy] = useState(true);

  useEffect(() => {
    let active = true;
    Promise.allSettled([
      getLocalStudySummary(userId),
      loadBravoWallet(userId),
    ]).then(([localResult, walletResult]) => {
      if (!active) return;
      if (localResult.status === 'fulfilled') setSummary(localResult.value);
      if (walletResult.status === 'fulfilled') setWallet(walletResult.value);
      setBusy(false);
    });
    return () => { active = false; };
  }, [userId]);

  const materialCount = Number(summary?.document_count || 0);
  const pending = Number(summary?.pending_session_count || 0);
  const bravos = Number(wallet?.total_bravos || 0);
  const progress = Math.min(100, Math.round((bravos / 100) * 100));

  return <section className="ds-page student-overview-grid" aria-label="Study overview">
    <SectionHeading
      eyebrow="YOUR WORKSPACE"
      title="Study at a glance"
      description="Your progress, materials and upcoming academic activity."
    />

    <div className="ds-kpi-grid">
      <KpiCard icon={Coins} label="Bravos this week" value={busy ? '—' : bravos} hint={wallet?.is_cached ? 'Showing the last saved balance.' : 'Earned by studying consistently.'} to="/bravos" />
      <KpiCard icon={BookOpen} label="My materials" value={busy ? '—' : materialCount} hint="Saved in this browser for offline reading." tone="green" to="/materials" />
      <KpiCard icon={RefreshCw} label="Sync queue" value={busy ? '—' : pending} hint={pending ? `${formatMinutes(summary.pending_active_seconds)} saved for sync.` : 'Study activity waiting to sync.'} tone="amber" to="/study-room" />
      <KpiCard icon={CalendarDays} label="Upcoming events" value={events.length} hint="Arena and study milestones." tone="indigo" />
    </div>

    <div className="ds-grid-2">
      <article className="ds-card">
        <div className="ds-card-header">
          <div>
            <h2 className="ds-card-title">Continue studying</h2>
            <p className="ds-card-subtitle">Pick up where you left off in your course material.</p>
          </div>
          <span className="status-pill status-active">In progress</span>
        </div>
        <div style={{ display: 'flex', gap: 14, alignItems: 'center' }}>
          <span className="ds-kpi-icon" style={{ width: 52, height: 52, borderRadius: 12 }}><FileText size={22} /></span>
          <div style={{ flex: 1 }}>
            <strong style={{ display: 'block', fontSize: '0.9rem' }}>Study Room</strong>
            <small style={{ color: 'var(--text-muted)' }}>{materialCount ? `${materialCount} materials in your library` : 'Add your first PDF or presentation'}</small>
          </div>
          <Link to="/study-room" className="button button-primary button-small">Open <ArrowRight size={14} /></Link>
        </div>
        <div style={{ marginTop: 18 }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 8, fontSize: '0.76rem', color: 'var(--text-muted)' }}>
            <span>Weekly Bravo goal</span><strong>{progress}%</strong>
          </div>
          <ProgressTrack value={progress} />
        </div>
      </article>

      <article className="ds-card">
        <div className="ds-card-header">
          <div>
            <h2 className="ds-card-title">Upcoming events</h2>
            <p className="ds-card-subtitle">Deadlines and study milestones.</p>
          </div>
          <Link to="/competitions" className="text-link">View all</Link>
        </div>
        <div className="ds-list">
          {events.map(({ icon: Icon, title, detail, tone }) => <div className="ds-list-row" key={title}>
            <span className="ds-kpi-icon"><Icon size={16} /></span>
            <div style={{ flex: 1 }}>
              <strong>{title}</strong><small>{detail}</small>
            </div>
            <span className={`status-pill ${tone}`}><ChevronRight size={13} /></span>
          </div>)}
        </div>
      </article>
    </div>

    {wallet?.is_cached && <div className="overview-offline-note"><WifiOff size={14} /> Wallet balance is cached from {wallet.cached_at ? new Date(wallet.cached_at).toLocaleString() : 'your last online visit'}.</div>}
  </section>;
}
