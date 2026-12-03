import { BookOpen, CalendarDays, CheckCircle2, GraduationCap, UserRound, WalletCards } from 'lucide-react';
import { Link } from 'react-router-dom';
import { KpiCard, SectionHeading } from '../../components/DesignSystem.jsx';

const records = [
  ['Weekly Arena · Round 04', 'Registered', 'ETB 50', 'Payment verified'],
  ['Biology board exam', 'Completed', '82%', 'Server scored'],
  ['Grand Competition', 'Registered', 'ETB 100', 'Awaiting exam'],
];

export default function AdminStudentDetails() {
  return <section className="ds-page admin-section">
    <SectionHeading
      eyebrow="STUDENT MANAGEMENT"
      title="Student details"
      description="Profile, academic record and competition history for one learner."
      action={<Link className="button button-outline button-compact" to="/admin/students">Back to students</Link>}
    />

    <div className="ds-kpi-grid">
      <KpiCard icon={GraduationCap} label="Academic level" value="Grade 9–12 / Freshman" hint="Natural Science" />
      <KpiCard icon={BookOpen} label="Materials" value="12" hint="3 added this week" tone="green" />
      <KpiCard icon={CheckCircle2} label="Exams completed" value="2" hint="Average score 78%" tone="amber" />
      <KpiCard icon={WalletCards} label="Payments" value="0" hint="No pending review" tone="indigo" />
    </div>

    <div className="ds-grid-2">
      <article className="ds-card">
        <div className="ds-card-header">
          <div><h2 className="ds-card-title">Student profile</h2><p className="ds-card-subtitle">Registered academic details.</p></div>
          <span className="status-pill status-active">Active</span>
        </div>
        <div className="ds-list">
          {[
            [UserRound, 'Full name', 'Student Member'],
            [GraduationCap, 'School', 'Addis Ababa Science School'],
            [BookOpen, 'Stream', 'Natural Science'],
            [CalendarDays, 'Registered', '12 Aug 2026'],
          ].map(([Icon, label, value]) => <div className="ds-list-row" key={label}>
            <span className="ds-kpi-icon"><Icon size={15} /></span>
            <div><strong>{label}</strong><small>{value}</small></div>
          </div>)}
        </div>
      </article>

      <article className="ds-card">
        <div className="ds-card-header">
          <div><h2 className="ds-card-title">Activity</h2><p className="ds-card-subtitle">Recent exams and competition entries.</p></div>
        </div>
        <div className="admin-table-wrap">
          <table className="admin-table">
            <thead><tr><th>Record</th><th>Status</th><th>Value</th><th>Note</th></tr></thead>
            <tbody>{records.map(([name, status, value, note]) => <tr key={name}>
              <td><strong>{name}</strong></td>
              <td><span className={`status-pill ${status === 'Completed' ? 'status-active' : 'status-pending'}`}>{status}</span></td>
              <td>{value}</td>
              <td>{note}</td>
            </tr>)}</tbody>
          </table>
        </div>
      </article>
    </div>
  </section>;
}
