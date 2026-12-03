import { useState } from 'react';
import {
  ArrowRight, BookOpenCheck, Check, CreditCard, FileCheck2, GraduationCap,
  Sparkles, Trophy, WalletCards,
} from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { Brand } from '../components/UI.jsx';
import { ProgressTrack, SectionHeading } from '../components/DesignSystem.jsx';
import { useAuth } from '../context/AuthContext.jsx';
import {
  ACADEMIC_LEVELS,
  ACADEMIC_TRACKS,
  defaultLevelForTrack,
  levelsForTrack,
  normalizeLevelId,
  trackForLevel,
} from '../lib/academic.js';
import { completeOnboarding } from '../lib/onboarding.js';

const onboarding = [
  { icon: Trophy, title: 'Join a competition', text: 'Browse competitions that are open to your academic profile and read the entry rules first.' },
  { icon: CreditCard, title: 'Submit your payment', text: 'Pay using the published Telebirr or CBE Birr instructions, then upload the receipt for an administrator to verify.' },
  { icon: BookOpenCheck, title: 'Prepare with your materials', text: 'Add PDFs and presentations to your Study Room. They stay in your browser and open even when you are offline.' },
  { icon: WalletCards, title: 'Track your Bravos', text: 'Bravos measure study engagement and daily consistency. They are not money and do not count as exam marks.' },
  { icon: FileCheck2, title: 'Take scheduled exams', text: 'Competition results are based on examination performance. Rankings and reward calculations are finalized on the server.' },
  { icon: GraduationCap, title: 'Review results and rewards', text: 'If you qualify, an administrator records your manual payout and transaction reference in your competition history.' },
];

export default function WelcomePage() {
  const { account, refreshAccount } = useAuth();
  const navigate = useNavigate();
  const firstName = (account?.profile.full_name || 'Student').split(' ')[0];

  const initialLevel = normalizeLevelId(
    account?.profile?.academic_level_id || account?.profile?.academic_level,
  ) || 'grade_12';
  const initialTrack = trackForLevel(initialLevel) || 'high_school';

  const [track, setTrack] = useState(initialTrack);
  const [selected, setSelected] = useState(initialLevel);
  const [university, setUniversity] = useState(account?.profile?.university || '');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const levels = levelsForTrack(ACADEMIC_LEVELS, track);

  function chooseTrack(nextTrack) {
    setTrack(nextTrack);
    if (trackForLevel(selected) !== nextTrack) {
      setSelected(defaultLevelForTrack(nextTrack));
    }
  }

  async function finishOnboarding() {
    setBusy(true);
    setError('');

    try {
      await completeOnboarding(account, { levelId: selected, university });
      try {
        if (account?.user) await refreshAccount(account.user);
      } catch {
        // The local onboarding marker is already saved; the next sync refreshes.
      }
      navigate('/dashboard', { replace: true });
    } catch (nextError) {
      setError(nextError.message || 'Your academic path could not be saved.');
    } finally {
      setBusy(false);
    }
  }

  return <main className="welcome-page">
    <header className="welcome-header wrap"><Brand /><span>STUDENT ONBOARDING</span></header>
    <section className="welcome-content wrap ds-page">
      <SectionHeading
        eyebrow="WELCOME TO BR@VO ACADEMY"
        title={`Welcome, ${firstName}.`}
        description="Choose your track once, then move from learning to competition with confidence."
      />

      <div className="ds-stepper" aria-label="Onboarding progress">
        <span className="ds-step active"><b>1</b> Academic path</span>
        <span className="ds-step-line" />
        <span className="ds-step active"><b>2</b> Explore BR@VO</span>
        <span className="ds-step-line" />
        <span className="ds-step"><b>3</b> Start studying</span>
      </div>

      <div className="ds-grid-2">
        <article className="ds-card">
          <div className="ds-card-header">
            <div>
              <h2 className="ds-card-title">Choose your academic path</h2>
              <p className="ds-card-subtitle">This is saved to your profile and sets your default competition category. Resources and examinations stay open to everyone.</p>
            </div>
            <span className="status-pill status-active">Step 1 of 3</span>
          </div>

          <div className="level-options" style={{ display: 'grid', gap: 10 }}>
            <div className="track-options" style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
              {ACADEMIC_TRACKS.map((option) => <button
                type="button"
                key={option.id}
                className={`level-option${track === option.id ? ' selected' : ''}`}
                onClick={() => chooseTrack(option.id)}
                aria-pressed={track === option.id}
              >
                <span className="option-radio">{track === option.id && <span />}</span>
                <span><strong>{option.name}</strong><small>{option.description}</small></span>
              </button>)}
            </div>

            {levels.map((level) => <button
              type="button"
              key={level.id}
              className={`level-option${selected === level.id ? ' selected' : ''}`}
              onClick={() => setSelected(level.id)}
              aria-pressed={selected === level.id}
            >
              <span className="option-radio">{selected === level.id && <span />}</span>
              <span><strong>{level.name}</strong><small>{track === 'university' ? 'First-year university study' : 'Secondary school'}</small></span>
            </button>)}
          </div>

          {track === 'university' && <label className="field-label" style={{ marginTop: 12 }}>
            University
            <input
              className="competition-input"
              value={university}
              onChange={(event) => setUniversity(event.target.value)}
              placeholder="e.g. Addis Ababa University"
            />
          </label>}

          <div style={{ marginTop: 18 }}>
            <ProgressTrack value={selected ? 66 : 33} />
          </div>

          {error && <p className="form-error" role="alert" style={{ marginTop: 12 }}>{error}</p>}

          <button
            type="button"
            className="button button-primary"
            style={{ marginTop: 18 }}
            onClick={finishOnboarding}
            disabled={busy || !selected}
          >
            {busy ? 'Saving your path…' : 'Continue to my workspace'} <ArrowRight size={16} />
          </button>
        </article>

        <article className="ds-card ds-illustration">
          <div style={{ position: 'relative', textAlign: 'center', padding: 24 }}>
            <span className="ds-kpi-icon" style={{ width: 68, height: 68, margin: '0 auto 16px', borderRadius: 20 }}>
              <GraduationCap size={34} />
            </span>
            <div className="eyebrow"><Sparkles size={14} /> READY WHEN YOU ARE</div>
            <h2 style={{ margin: '4px 0 8px' }}>Learn. Practise. Compete.</h2>
            <p style={{ maxWidth: 360, margin: '0 auto 18px', color: 'var(--text-muted)', fontSize: '0.86rem' }}>
              Your {ACADEMIC_LEVELS.find((level) => level.id === selected)?.name || 'academic'} path is ready. Study with purpose, then test what you know in a scheduled examination.
            </p>
            <span className="status-pill status-active"><Check size={13} /> Profile checked</span>
          </div>
        </article>
      </div>

      <div className="welcome-heading"><div className="eyebrow"><span className="live-dot" /> A CLEAR START</div><h2>How BR@VO Academy works</h2><p>Here is the full journey, from your first competition to a finalized result.</p></div>
      <div className="onboarding-grid">{onboarding.map(({ icon: Icon, title, text }, index) => <article className="onboarding-card" key={title}>
        <div className="onboarding-card-head"><span className="onboarding-icon"><Icon size={19} /></span><span>{String(index + 1).padStart(2, '0')}</span></div>
        <h2>{title}</h2><p>{text}</p>
      </article>)}</div>
      <div className="welcome-note"><FileCheck2 size={18} /><p>Competition fees, schedules, capacity, prize rules, and refund terms will be shown before registration. Only pay after checking the rules for that specific competition.</p></div>
    </section>
  </main>;
}
