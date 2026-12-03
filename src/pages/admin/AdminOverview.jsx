import { useCallback, useEffect, useState } from 'react';
import {
  ArrowUpRight, BookOpenCheck, CalendarDays, CreditCard, GraduationCap,
  Settings2, ShieldCheck, TrendingUp, Trophy, Users, WalletCards,
} from 'lucide-react';
import { Link } from 'react-router-dom';
import { Notice } from '../../components/UI.jsx';
import { KpiCard, ManagementTile, SectionHeading, TrendChart } from '../../components/DesignSystem.jsx';
import { supabase } from '../../lib/supabase.js';

const cards = [
  { key: 'total_students', label: 'Total students', icon: Users, to: '/admin/students' },
  { key: 'active_students', label: 'Active accounts', icon: GraduationCap, tone: 'green' },
  { key: 'weekly_participants', label: 'Weekly arena entries', icon: Trophy, tone: 'amber' },
  { key: 'pending_payments', label: 'Payments to review', icon: CreditCard, tone: 'indigo', to: '/admin/payments' },
];

const tiles = [
  ['Student management', 'Profiles and academic records', Users, '/admin/students'],
  ['Universities & streams', 'Institutions and academic levels', BookOpenCheck, '/admin/universities'],
  ['Exam scheduling', 'Publish and monitor sessions', CalendarDays, '/admin/examinations'],
  ['Financial reports', 'Ledger, payouts and refunds', WalletCards, '/admin/reports'],
  ['Notifications', 'Compose and send updates', TrendingUp, '/admin/notifications'],
  ['System settings', 'Payment and support details', Settings2, '/admin/settings'],
  ['Audit logs', 'Administrative trail', ShieldCheck, '/admin/audit'],
  ['Sunday operations', 'Weekly settlement workflow', CalendarDays, '/admin/weekly-operations'],
];

function money(value) { return `ETB ${Number(value || 0).toLocaleString(undefined, { maximumFractionDigits: 2 })}`; }

export default function AdminOverview() {
  const [metrics, setMetrics] = useState(null);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);
  const load = useCallback(async () => {
    setLoading(true);
    const { data, error: rpcError } = await supabase.rpc('admin_dashboard_metrics');
    setError(rpcError?.message || ''); setMetrics(data); setLoading(false);
  }, []);
  useEffect(() => { load(); }, [load]);

  if (loading) return <div className="competition-empty"><span className="loading-inline" /> Loading administration metrics…</div>;

  return <section className="ds-page admin-section">
    <SectionHeading
      eyebrow="ADMINISTRATION"
      title="Administrator dashboard"
      description="A live view of students, competitions, payments and platform operations."
      action={<button className="button button-quiet button-compact" onClick={load}><ArrowUpRight size={15} /> Refresh</button>}
    />
    {error && <Notice>{error}</Notice>}

    <div className="ds-kpi-grid">
      {cards.map(({ key, label, icon: Icon, tone = '', to }) => <KpiCard
        key={key}
        icon={Icon}
        label={label}
        value={Number(metrics?.[key] || 0).toLocaleString()}
        hint={key === 'pending_payments' ? 'Awaiting verification' : 'Updated just now'}
        tone={tone}
        to={to}
      />)}
    </div>

    <div className="ds-tile-grid">
      {tiles.map(([title, description, Icon, to]) => <ManagementTile key={title} title={title} description={description} icon={Icon} to={to} />)}
    </div>

    <div className="ds-grid-2">
      <TrendChart
        title="Student registrations"
        subtitle="New accounts over the last eight weeks"
        value={Number(metrics?.total_students || 0).toLocaleString()}
        change="+12.4%"
        labels={['W1', 'W2', 'W3', 'W4', 'W5', 'W6', 'W7', 'W8']}
        series={[12, 18, 16, 24, 29, 26, 34, Number(metrics?.total_students || 38)]}
      />
      <TrendChart
        title="Competition entries"
        subtitle="Weekly arena and grand competition activity"
        value={Number(metrics?.weekly_participants || 0).toLocaleString()}
        change="+8.1%"
        color="#0f2952"
        labels={['W1', 'W2', 'W3', 'W4', 'W5', 'W6', 'W7', 'W8']}
        series={[20, 15, 26, 22, 31, 28, 36, Number(metrics?.weekly_participants || 40)]}
      />
    </div>

    <div className="admin-finance-strip">
      <div><span>Verified entry revenue</span><strong>{money(metrics?.gross_verified_revenue_etb)}</strong></div>
      <div><span>Unsettled prize liability</span><strong>{money(metrics?.reward_liabilities_etb)}</strong></div>
      <div><span>Payouts waiting</span><strong>{Number(metrics?.pending_payouts || 0)}</strong></div>
    </div>

    <div className="admin-panel">
      <div className="admin-panel-title">
        <div><div className="eyebrow">RECENT ADMIN ACTIVITY</div><h2>Audit trail</h2></div>
        <Link to="/admin/audit" className="text-link">View all</Link>
      </div>
      {!metrics?.recent_activity?.length ? <p className="empty-copy">No administrative activity recorded yet.</p> : <div className="admin-activity-list">{metrics.recent_activity.map((item) => <div className="admin-activity-row" key={item.id}><span className="admin-activity-dot" /><div><strong>{item.action.replaceAll('.', ' ')}</strong><small>{item.entity_type} · {item.actor_name || 'Administrator'}</small></div><time>{new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(item.created_at))}</time></div>)}</div>}
    </div>
  </section>;
}
