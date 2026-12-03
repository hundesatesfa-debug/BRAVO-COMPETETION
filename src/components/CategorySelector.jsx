import { useEffect, useState } from 'react';
import { Building2, GraduationCap } from 'lucide-react';
import { isSchoolLevel, loadAcademicOptions } from '../lib/academic.js';

export default function CategorySelector({
  level,
  university,
  onLevelChange,
  onUniversityChange,
  title = 'Choose a category',
  description = 'Pick where you want to start.',
}) {
  const [levels, setLevels] = useState([]);
  const [universities, setUniversities] = useState([]);

  useEffect(() => {
    let mounted = true;

    loadAcademicOptions().then((options) => {
      if (mounted) {
        setLevels(options.levels);
        setUniversities(options.universities);
      }
    });

    return () => { mounted = false; };
  }, []);

  return <article className="ds-card category-selector">
    <div className="ds-card-header">
      <div>
        <h3 className="ds-card-title">{title}</h3>
        <p className="ds-card-subtitle">{description}</p>
      </div>
      <GraduationCap size={18} />
    </div>
    <div className="ds-grid-2">
      <label className="field-label">
        Academic level
        <div className="input-wrap">
          <GraduationCap size={16} />
          <select value={level} onChange={(event) => onLevelChange(event.target.value)}>
            <option value="">Select a grade or freshman</option>
            {levels.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
          </select>
        </div>
      </label>

      {level === 'freshman' && <label className="field-label">
        University
        <div className="input-wrap">
          <Building2 size={16} />
          <select value={university} onChange={(event) => onUniversityChange(event.target.value)}>
            <option value="">Any Ethiopian university</option>
            {universities.map((name) => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
      </label>}

      {isSchoolLevel(level) && <div className="ds-note">Grade 9–12 materials are open to every learner.</div>}
    </div>
  </article>;
}
