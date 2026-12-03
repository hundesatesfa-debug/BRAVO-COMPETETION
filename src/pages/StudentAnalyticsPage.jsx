import { useEffect, useState } from 'react';
import {
  Activity, Award, BarChart3, ClipboardList, Sparkles, Target, TrendingUp, Trophy,
} from 'lucide-react';
import { BarChart, KpiCard, RadialGauge, SectionHeading, TrendChart } from '../components/DesignSystem.jsx';
import { useAuth } from '../context/AuthContext.jsx';
import { loadStudentAnalytics, percentileFromScore } from '../lib/analytics.js';

function formatDate(value) {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? String(value) : date.toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric' });
}

export default function StudentAnalyticsPage() {
  const { account } = useAuth();
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  useEffect(() => {
    let mounted = true;

    loadStudentAnalytics(account?.user?.id)
      .then((result) => {
        if (mounted) setData(result);
      })
      .catch((loadError) => {
        if (mounted) setError(loadError.message || 'Your analytics could not be loaded.');
      })
      .finally(() => {
        if (mounted) setLoading(false);
      });

    return () => { mounted = false; };
  }, [account?.user?.id]);

  const trend = data?.trend || [];
  const byCourse = data?.byCourse || [];
  const rows = data?.rows || [];
  const average = Number(data?.average || 0);
  const best = Number(data?.best || 0);
  const percentile = percentileFromScore(average);

  return <section className="ds-page" aria-label="Student performance analytics">
    <SectionHeading
      eyebrow="PERFORMANCE ANALYTICS"
      title="Your progress, in context"
      description="Scores from your examinations and competitions, summarized over time."
      action={<span className={`ds-source-chip${data?.source === 'sample' ? ' preview' : ''}`}>
        {data?.source === 'sample' ? 'Preview data' : 'Live data'}
      </span>}
    />

    {error && <div className="competition-empty"><Activity size={22} /><h3>Analytics unavailable</h3><p>{error}</p></div>}

    {loading ? (
      <div className="competition-empty"><span className="loading-inline" /> Preparing your analytics…</div>
    ) : (
      <>
        <div className="ds-kpi-grid">
          <KpiCard icon={ClipboardList} label="Assessments" value={data?.count || 0} hint="Scored attempts" tone="indigo" />
          <KpiCard icon={TrendingUp} label="Average score" value={`${average}%`} hint="Across all attempts" />
          <KpiCard icon={Award} label="Best score" value={`${best}%`} hint="Your highest result" tone="amber" />
          <KpiCard icon={Trophy} label="Competitions" value={rows.filter((row) => row.type === 'Competition').length} hint="Ranked events joined" tone="green" />
        </div>

        <div className="ds-gauge-grid">
          <RadialGauge label="Average score" value={average} caption="All assessments" color="#2563eb" />
          <RadialGauge label="Estimated percentile" value={percentile} caption="Better than this share of learners" color="#0f2952" />
          <RadialGauge label="Latest result" value={data?.latest || 0} caption="Most recent attempt" color="#f59e0b" />
        </div>

        <TrendChart
          title="Score trend"
          subtitle="Your last eight scored attempts"
          value={`${average}%`}
          change={`Best ${best}%`}
          labels={trend.map((item) => item.label)}
          series={trend.map((item) => item.value)}
        />

        <BarChart
          title="Performance by course"
          subtitle="Average score for every course you have attempted"
          labels={byCourse.map((item) => item.label)}
          series={byCourse.map((item) => item.value)}
        />

        <article className="ds-card">
          <div className="ds-card-header">
            <div>
              <h3 className="ds-card-title">Recent attempts</h3>
              <p className="ds-card-subtitle">Every scored session shown with its source.</p>
            </div>
            <Target size={18} />
          </div>
          <div className="admin-table-wrap">
            <table className="admin-table">
              <thead><tr><th>Assessment</th><th>Type</th><th>Score</th><th>Rank</th><th>Completed</th></tr></thead>
              <tbody>
                {[...rows].reverse().slice(0, 8).map((row) => <tr key={row.id}>
                  <td><strong>{row.title}</strong><small>{row.course}</small></td>
                  <td>{row.type}</td>
                  <td><strong>{row.score}%</strong></td>
                  <td>{row.rank ? `#${row.rank}` : '—'}</td>
                  <td>{formatDate(row.completed_at)}</td>
                </tr>)}
              </tbody>
            </table>
          </div>
        </article>

        {data?.source === 'sample' && <p className="ds-note"><Sparkles size={15} /> Complete an examination to replace this preview with your own results.</p>}
      </>
    )}
  </section>;
}
