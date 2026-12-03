import { useEffect, useState } from 'react';
import {
  Activity, Award, BarChart3, ClipboardList, GraduationCap, Sparkles, TrendingUp, UsersRound,
} from 'lucide-react';
import { BarChart, KpiCard, RadialGauge, SectionHeading, TrendChart } from '../../components/DesignSystem.jsx';
import { loadAdminAnalytics, percentileFromScore } from '../../lib/analytics.js';

function formatDate(value) {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? String(value) : date.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
}

export default function AdminAnalyticsPage() {
  const [data, setData] = useState(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  useEffect(() => {
    let mounted = true;

    loadAdminAnalytics()
      .then((result) => {
        if (mounted) setData(result);
      })
      .catch((loadError) => {
        if (mounted) setError(loadError.message || 'Performance analytics could not be loaded.');
      })
      .finally(() => {
        if (mounted) setLoading(false);
      });

    return () => { mounted = false; };
  }, []);

  const trend = data?.trend || [];
  const byCourse = data?.byCourse || [];
  const topStudents = data?.topStudents || [];
  const rows = data?.rows || [];
  const average = Number(data?.average || 0);
  const passRate = rows.length ? Math.round((rows.filter((row) => row.score >= 70).length / rows.length) * 100) : 0;
  const uniqueLearners = new Set(rows.map((row) => row.user_id || row.student)).size;

  return <section className="ds-page admin-section" aria-label="Student performance analytics">
    <SectionHeading
      eyebrow="ADMIN ANALYTICS"
      title="Student performance"
      description="Cohort-wide examination and competition results at a glance."
      action={<span className={`ds-source-chip${data?.source === 'sample' ? ' preview' : ''}`}>
        {data?.source === 'sample' ? 'Preview data' : 'Live data'}
      </span>}
    />

    {error && <div className="competition-empty"><Activity size={22} /><h3>Analytics unavailable</h3><p>{error}</p></div>}

    {loading ? (
      <div className="competition-empty"><span className="loading-inline" /> Aggregating performance data…</div>
    ) : (
      <>
        <div className="ds-kpi-grid">
          <KpiCard icon={ClipboardList} label="Scored attempts" value={data?.count || 0} hint="Exams and competitions" tone="indigo" />
          <KpiCard icon={UsersRound} label="Active learners" value={uniqueLearners} hint="With at least one score" tone="green" />
          <KpiCard icon={TrendingUp} label="Cohort average" value={`${average}%`} hint="Across all attempts" />
          <KpiCard icon={Award} label="Pass rate" value={`${passRate}%`} hint="Scores of 70% or higher" tone="amber" />
        </div>

        <div className="ds-gauge-grid">
          <RadialGauge label="Cohort average" value={average} caption="All scored attempts" color="#2563eb" />
          <RadialGauge label="Pass rate" value={passRate} caption="At or above 70%" color="#0f2952" />
          <RadialGauge label="Estimated percentile" value={percentileFromScore(average)} caption="Cohort benchmark" color="#f59e0b" />
        </div>

        <div className="ds-grid-2">
          <TrendChart
            title="Cohort score trend"
            subtitle="Average score by recent attempt date"
            value={`${average}%`}
            change={`${data?.count || 0} attempts`}
            labels={trend.map((item) => item.label)}
            series={trend.map((item) => item.value)}
          />
          <BarChart
            title="Average by course"
            subtitle="Where learners are strongest and weakest"
            labels={byCourse.map((item) => item.label)}
            series={byCourse.map((item) => item.value)}
          />
        </div>

        <article className="ds-card">
          <div className="ds-card-header">
            <div>
              <h3 className="ds-card-title">Top learners</h3>
              <p className="ds-card-subtitle">Ranked by average score across recorded attempts.</p>
            </div>
            <GraduationCap size={18} />
          </div>
          <div className="admin-table-wrap">
            <table className="admin-table">
              <thead><tr><th>Learner</th><th>Average</th><th>Attempts</th><th>Standing</th></tr></thead>
              <tbody>
                {topStudents.map((student, index) => <tr key={student.name}>
                  <td><strong>{student.name}</strong></td>
                  <td><strong>{student.average}%</strong></td>
                  <td>{student.attempts}</td>
                  <td>{index === 0 ? 'Top performer' : index < 3 ? 'Strong' : 'Progressing'}</td>
                </tr>)}
              </tbody>
            </table>
          </div>
        </article>

        <article className="ds-card">
          <div className="ds-card-header">
            <div>
              <h3 className="ds-card-title">Latest results</h3>
              <p className="ds-card-subtitle">Most recent scored activity across the platform.</p>
            </div>
            <BarChart3 size={18} />
          </div>
          <div className="admin-table-wrap">
            <table className="admin-table">
              <thead><tr><th>Learner</th><th>Assessment</th><th>Type</th><th>Score</th><th>Date</th></tr></thead>
              <tbody>
                {rows.slice(0, 10).map((row) => <tr key={row.id}>
                  <td><strong>{row.student}</strong></td>
                  <td>{row.title}</td>
                  <td>{row.type}</td>
                  <td><strong>{row.score}%</strong></td>
                  <td>{formatDate(row.completed_at)}</td>
                </tr>)}
              </tbody>
            </table>
          </div>
        </article>

        {data?.source === 'sample' && <p className="ds-note"><Sparkles size={15} /> Connect scored sessions to replace this preview with live results.</p>}
      </>
    )}
  </section>;
}
