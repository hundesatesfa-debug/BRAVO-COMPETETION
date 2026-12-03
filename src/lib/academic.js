import { supabase } from './supabase.js';

export const ACADEMIC_TRACKS = [
  {
    id: 'high_school',
    name: 'High School',
    description: 'Grade 9 to Grade 12',
    defaultLevel: 'grade_9',
  },
  {
    id: 'university',
    name: 'University / Freshman',
    description: 'First-year university study',
    defaultLevel: 'freshman',
  },
];

export const ACADEMIC_LEVELS = [
  { id: 'grade_9', name: 'Grade 9', track: 'high_school' },
  { id: 'grade_10', name: 'Grade 10', track: 'high_school' },
  { id: 'grade_11', name: 'Grade 11', track: 'high_school' },
  { id: 'grade_12', name: 'Grade 12', track: 'high_school' },
  { id: 'freshman', name: 'University Freshman', track: 'university' },
];

const LEVEL_ALIASES = {
  grade_9: 'grade_9',
  'grade 9': 'grade_9',
  grade_10: 'grade_10',
  'grade 10': 'grade_10',
  grade_11: 'grade_11',
  'grade 11': 'grade_11',
  grade_12: 'grade_12',
  'grade 12': 'grade_12',
  freshman: 'freshman',
  'university freshman': 'freshman',
  university_freshman: 'freshman',
  universityfreshman: 'freshman',
};

export function normalizeLevelId(value) {
  if (!value) return null;
  const key = String(value).trim().toLowerCase();
  return LEVEL_ALIASES[key] || (ACADEMIC_LEVELS.some((level) => level.id === key) ? key : null);
}

export function levelName(value) {
  const id = normalizeLevelId(value);
  return ACADEMIC_LEVELS.find((level) => level.id === id)?.name || value || '';
}

export function trackForLevel(value) {
  const id = normalizeLevelId(value);
  if (!id) return null;
  return ACADEMIC_LEVELS.find((level) => level.id === id)?.track || null;
}

export function levelsForTrack(levels, trackId) {
  const source = levels?.length ? levels : ACADEMIC_LEVELS;
  return source
    .map((level) => ({ ...level, track: level.track || trackForLevel(level.id) }))
    .filter((level) => !trackId || level.track === trackId);
}

export function defaultLevelForTrack(trackId) {
  return ACADEMIC_TRACKS.find((track) => track.id === trackId)?.defaultLevel || 'grade_9';
}

export const ETHIOPIAN_UNIVERSITIES = [
  'Addis Ababa University',
  'Jimma University',
  'University of Gondar',
  'Hawassa University',
  'Debre Berhan University',
  'Haramaya University',
  'Mekelle University',
  'Ambo University',
  'Arsi University',
  'Assosa University',
  'Aksum University',
  'Dilla University',
  'Dire Dawa University',
  'Debre Markos University',
  'Kotebe Education University',
  'Jigjiga University',
  'Semera University',
  'Wolaita Sodo University',
  'Wolkite University',
  'Adigrat University',
  'Bonga University',
  'Bule Hora University',
  'Injibara University',
  'Debre Tabor University',
  'Dembi Dolo University',
  'Gambella University',
  'Jinka University',
  'Kebri Dehar University',
  'Madda Walabu University',
  'Mekdela Amba University',
  'Mattu University',
  'Mizan-Tepi University',
  'Oda Bultum University',
  'Raya University',
  'Wachamo University',
  'Woldia University',
  'Selale University',
  'Borena University',
  'Debark University',
  'Arba Minch University',
  'Warabe University',
  'Wollega University',
  'Wollo University',
  'Bahir Dar University',
  'Oromia State University',
  'Ethiopian Police University',
];

export function isSchoolLevel(levelId) {
  return trackForLevel(levelId) === 'high_school';
}

export async function loadAcademicOptions() {
  let levels = ACADEMIC_LEVELS;
  let universities = ETHIOPIAN_UNIVERSITIES;

  if (supabase) {
    const [levelsResult, universitiesResult] = await Promise.allSettled([
      supabase.from('academic_levels').select('id,name').order('sort_order'),
      supabase.from('universities').select('name').eq('active', true).order('name'),
    ]);

    if (levelsResult.status === 'fulfilled' && !levelsResult.value.error && levelsResult.value.data?.length) {
      levels = levelsResult.value.data;
    }

    if (universitiesResult.status === 'fulfilled' && !universitiesResult.value.error && universitiesResult.value.data?.length) {
      universities = universitiesResult.value.data.map((row) => row.name).filter(Boolean);
    }
  }

  return {
    levels: levels.map((level) => {
      // Production ids are bigint; the UI works in stable text codes. Keep the
      // database id separately and expose the code as the option value.
      const code = normalizeLevelId(level.name)
        || normalizeLevelId(level.id)
        || String(level.id);
      return {
        ...level,
        id: code,
        code,
        db_id: level.id,
        track: level.track || level.track_id || trackForLevel(code),
      };
    }),
    universities,
  };
}
