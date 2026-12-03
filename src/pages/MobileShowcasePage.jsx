import {
  Bell, BookOpen, CheckCircle2, Coins, CreditCard, GraduationCap, Home,
  Settings2, Trophy, UserRound, WalletCards,
} from 'lucide-react';
import { Link } from 'react-router-dom';
import { PhoneFrame, PhoneHeader, ProgressTrack, SectionHeading } from '../components/DesignSystem.jsx';

const entries = [
  ['Bravo Wallet', 'Weekly points', Coins],
  ['Study Room', '3 materials ready', BookOpen],
  ['Competitions', '2 open entries', Trophy],
  ['Examinations', '1 scheduled', CheckCircle2],
];

const materials = [
  ['Biology', 'Cell structure · 18 pages'],
  ['Mathematics', 'Functions · 12 pages'],
  ['Physics', 'Motion · 9 pages'],
];

export default function MobileShowcasePage() {
  return <main className="ds-showcase">
    <div className="ds-showcase-head">
      <SectionHeading
        eyebrow="BR@VO ACADEMY · MOBILE SYSTEM"
        title="Five mobile screens"
        description="Responsive student flows with compact headers, stacked cards and bottom navigation."
        action={<Link className="button button-outline button-compact" to="/">Back to site</Link>}
      />
    </div>

    <div className="ds-mobile-gallery">
      <PhoneFrame label="1 · Splash / entry" splash>
        <div className="ds-phone-splash">
          <span className="ds-brand-mark"><GraduationCap size={30} /></span>
          <div><h2>BR@VO</h2><p>ACADEMY</p></div>
          <p>Learn with purpose.<br />Compete with clarity.</p>
          <Link className="button button-primary" to="/login">Get started</Link>
          <p>Already registered? <Link style={{ color: '#ffffff', textDecoration: 'underline' }} to="/login">Sign in</Link></p>
        </div>
      </PhoneFrame>

      <PhoneFrame label="2 · Home dashboard">
        <div className="ds-phone-content">
          <PhoneHeader title="Good day, student" subtitle="Your BR@VO workspace is ready." />
          <div className="ds-mobile-card blue">
            <span style={{ fontSize: '0.68rem' }}>BRAVOS THIS WEEK</span>
            <h4 style={{ fontSize: '1.6rem', marginTop: 4 }}>68 <small>/ 100</small></h4>
            <p>Study consistently to earn more.</p>
          </div>
          <div className="ds-mobile-actions">
            {entries.map(([label, , Icon]) => <span className="ds-mobile-action" key={label}><Icon size={16} />{label.split(' ')[0]}</span>)}
          </div>
          <h4 style={{ margin: '14px 2px 8px', fontSize: '0.82rem' }}>Today</h4>
          {entries.slice(1).map(([title, detail, Icon]) => <div className="ds-mobile-card" key={title} style={{ display: 'flex', gap: 10, alignItems: 'center' }}>
            <span className="ds-kpi-icon"><Icon size={15} /></span>
            <div><h4>{title}</h4><p>{detail}</p></div>
          </div>)}
        </div>
        <div className="ds-bottom-nav"><span className="active">⌂ Home</span><span>▤ Study</span><span>◈ Wallet</span><span>✓ Exams</span><span>◎ Profile</span></div>
      </PhoneFrame>

      <PhoneFrame label="3 · Study / materials">
        <div className="ds-phone-content">
          <PhoneHeader title="My materials" subtitle="Study anywhere, even offline." />
          <div className="ds-mobile-card blue"><h4>Study Room</h4><p>Continue where you left off</p><ProgressTrack value={64} /></div>
          <div style={{ display: 'flex', gap: 8, margin: '14px 0', overflow: 'auto' }}>
            {['All', 'Biology', 'Maths', 'Physics'].map((chip, index) => <span key={chip} className={`status-pill ${index === 0 ? 'status-active' : ''}`}>{chip}</span>)}
          </div>
          {materials.map(([title, detail]) => <div className="ds-mobile-card" key={title}>
            <h4>{title}</h4><p>{detail}</p>
          </div>)}
        </div>
        <div className="ds-bottom-nav"><span>⌂ Home</span><span className="active">▤ Study</span><span>◈ Wallet</span><span>✓ Exams</span><span>◎ Profile</span></div>
      </PhoneFrame>

      <PhoneFrame label="4 · Wallet / competitions">
        <div className="ds-phone-content">
          <PhoneHeader title="Wallet" subtitle="Rewards and competition activity." />
          <div className="ds-mobile-card blue">
            <span style={{ fontSize: '0.68rem' }}>AVAILABLE BALANCE</span>
            <h4 style={{ fontSize: '1.6rem', marginTop: 4 }}>ETB 1,250</h4>
            <p>Competition wallet · Ethiopia</p>
          </div>
          <div className="ds-mobile-actions">
            {[['Add', WalletCards], ['Pay', CreditCard], ['History', Coins], ['Rules', Bell]].map(([label, Icon]) => <span className="ds-mobile-action" key={label}><Icon size={16} />{label}</span>)}
          </div>
          <h4 style={{ margin: '14px 2px 8px', fontSize: '0.82rem' }}>Open competitions</h4>
          <div className="ds-mobile-card"><h4>Weekly Arena · Grade 12</h4><p>Entry ETB 50 · Closes Sunday</p><span className="status-pill status-active">Open</span></div>
          <div className="ds-mobile-card"><h4>Grand Competition</h4><p>Entry ETB 100 · Registration soon</p><span className="status-pill status-pending">Upcoming</span></div>
        </div>
        <div className="ds-bottom-nav"><span>⌂ Home</span><span>▤ Study</span><span className="active">◈ Wallet</span><span>✓ Exams</span><span>◎ Profile</span></div>
      </PhoneFrame>

      <PhoneFrame label="5 · Profile / settings">
        <div className="ds-phone-content">
          <PhoneHeader title="Profile" subtitle="Account and preferences." />
          <div className="ds-mobile-card" style={{ textAlign: 'center' }}>
            <span className="ds-kpi-icon" style={{ width: 54, height: 54, margin: '0 auto 8px' }}><UserRound size={22} /></span>
            <h4>Student Member</h4><p>Grade 12 · Natural Science</p>
          </div>
          {[[Trophy, 'My results'], [Bell, 'Notifications'], [Settings2, 'Settings'], [GraduationCap, 'Academic profile']].map(([Icon, label]) => <div className="ds-mobile-card" key={label} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <span style={{ display: 'flex', alignItems: 'center', gap: 9 }}><Icon size={16} />{label}</span><span style={{ color: 'var(--text-light)' }}>›</span>
          </div>)}
          <div className="ds-mobile-card"><h4>Offline reading</h4><p>Saved materials stay on this device.</p><span className="status-pill status-active">Enabled</span></div>
        </div>
        <div className="ds-bottom-nav"><span>⌂ Home</span><span>▤ Study</span><span>◈ Wallet</span><span>✓ Exams</span><span className="active">◎ Profile</span></div>
      </PhoneFrame>
    </div>

    <div style={{ width: 'min(1240px, 100%)', margin: '28px auto 0', textAlign: 'center' }}>
      <Link className="button button-primary" to="/dashboard">Open the student workspace <Home size={15} /></Link>
    </div>
  </main>;
}
