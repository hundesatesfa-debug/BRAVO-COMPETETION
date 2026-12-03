import { useState } from 'react';
import {
  ArrowRight, BookOpen, CalendarDays, GraduationCap, Trophy,
} from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import CategorySelector from '../components/CategorySelector.jsx';
import { ManagementTile, SectionHeading } from '../components/DesignSystem.jsx';
import { useAuth } from '../context/AuthContext.jsx';

export default function StudentHubPage() {
  const navigate = useNavigate();
  const { account } = useAuth();
  const [selection, setSelection] = useState('');
  const [level, setLevel] = useState(account?.profile?.academic_level || '');
  const [university, setUniversity] = useState(account?.profile?.university || '');

  function open(type) {
    if (type === 'competitions') {
      navigate('/competitions');
      return;
    }

    setSelection(type);
  }

  function continueToSection() {
    const params = new URLSearchParams();
    if (level) params.set('level', level);
    if (level === 'freshman' && university) params.set('university', university);

    const query = params.toString();
    navigate(selection === 'resources' ? `/materials?${query}` : `/exams?${query}`);
  }

  const category = account?.profile?.academic_level || 'your registered category';

  return <section className="ds-page student-hub" aria-label="Learning workspace">
    <SectionHeading
      eyebrow="YOUR WORKSPACE"
      title="Choose where to start"
      description="Resources and examinations are open to everyone. Competitions stay inside your registered category."
    />

    <div className="ds-tile-grid hub-tile-grid">
      <button className="hub-tile" type="button" onClick={() => open('resources')}>
        <span className="hub-tile-icon blue"><BookOpen size={24} /></span>
        <strong>Resource</strong>
        <small>Browse notes, slides, and course files by grade or university.</small>
        <span className="hub-tile-action">Open resources <ArrowRight size={15} /></span>
      </button>

      <button className="hub-tile" type="button" onClick={() => open('examinations')}>
        <span className="hub-tile-icon amber"><CalendarDays size={24} /></span>
        <strong>Examination</strong>
        <small>Practice with timed assessments for the level you choose.</small>
        <span className="hub-tile-action">Open examinations <ArrowRight size={15} /></span>
      </button>

      <button className="hub-tile" type="button" onClick={() => open('competitions')}>
        <span className="hub-tile-icon green"><Trophy size={24} /></span>
        <strong>Competition</strong>
        <small>Join ranked events for {category} only.</small>
        <span className="hub-tile-action">Open competitions <ArrowRight size={15} /></span>
      </button>
    </div>

    {selection && <div className="hub-selection">
      <CategorySelector
        level={level}
        university={university}
        onLevelChange={setLevel}
        onUniversityChange={setUniversity}
        title={selection === 'resources' ? 'Choose your resource library' : 'Choose your examination set'}
        description={selection === 'resources'
          ? 'Select any grade, or freshman and your university. Nothing here is locked to your profile.'
          : 'Select any grade, or freshman and your university, to see matching examinations.'}
      />
      <div className="hub-selection-actions">
        <button className="button button-quiet" type="button" onClick={() => setSelection('')}>Back</button>
        <button className="button button-primary" type="button" onClick={continueToSection}>
          Continue <ArrowRight size={15} />
        </button>
      </div>
    </div>}

    <div className="ds-grid-2">
      <ManagementTile
        icon={GraduationCap}
        title="Performance analytics"
        description="See your score trend and course breakdown."
        to="/analytics"
      />
      <ManagementTile
        icon={Trophy}
        title="Leaderboard"
        description="Check the standings in your competition category."
        to="/leaderboard"
      />
    </div>
  </section>;
}
