import { supabase } from './supabase.js';

const sampleExamRows = [
  { id: 'sample-1', title: 'Biology · Cell structure', course: 'Biology', score: 82, completed_at: '2026-11-02', type: 'Exam' },
  { id: 'sample-2', title: 'Mathematics · Functions', course: 'Mathematics', score: 74, completed_at: '2026-11-09', type: 'Exam' },
  { id: 'sample-3', title: 'Physics · Motion', course: 'Physics', score: 88, completed_at: '2026-11-16', type: 'Exam' },
  { id: 'sample-4', title: 'Chemistry · Bonding', course: 'Chemistry', score: 69, completed_at: '2026-11-23', type: 'Exam' },
];

const sampleCompetitionRows = [
  { id: 'sample-c1', title: 'Weekly Arena · Round 03', course: 'Competition', score: 76, completed_at: '2026-11-05', type: 'Competition', rank: 4 },
  { id: 'sample-c2', title: 'Weekly Arena · Round 04', course: 'Competition', score: 91, completed_at: '2026-11-12', type: 'Competition', rank: 1 },
];

const sampleAdminRows = [
  { id: 'a1', user_id: 'u1', student: 'Selam Tesfaye', title: 'Biology · Cell structure', course: 'Biology', score: 94, completed_at: '2026-11-02', type: 'Exam' },
  { id: 'a2', user_id: 'u2', student: 'Daniel Kassa', title: 'Biology · Cell structure', course: 'Biology', score: 87, completed_at: '2026-11-02', type: 'Exam' },
  { id: 'a3', user_id: 'u3', student: 'Mekdes Ali', title: 'Mathematics · Functions', course: 'Mathematics', score: 91, completed_at: '2026-11-09', type: 'Exam' },
  { id: 'a4', user_id: 'u4', student: 'Yonas Bekele', title: 'Mathematics · Functions', course: 'Mathematics', score: 78, completed_at: '2026-11-09', type: 'Exam' },
  { id: 'a5', user_id: 'u5', student: 'Ruth Samuel', title: 'Physics · Motion', course: 'Physics', score: 96, completed_at: '2026-11-16', type: 'Exam' },
  { id: 'a6', user_id: 'u6', student: 'Abel Tadesse', title: 'Physics · Motion', course: 'Physics', score: 83, completed_at: '2026-11-16', type: 'Exam' },
  { id: 'a7', user_id: 'u1', student: 'Selam Tesfaye', title: 'Chemistry · Bonding', course: 'Chemistry', score: 88, completed_at: '2026-11-23', type: 'Exam' },
  { id: 'a8', user_id: 'u3', student: 'Mekdes Ali', title: 'Chemistry · Bonding', course: 'Chemistry', score: 72, completed_at: '2026-11-23', type: 'Exam' },
];

function asNumber(value) {
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

function formatDate(value) {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? String(value) : date.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
}

function normaliseExamRow(row, index) {
  const score = asNumber(row?.score ?? row?.final_score ?? row?.exam_score);
  if (score == null) return null;

  return {
    id: row.session_id || row.id || `exam-${index}`,
    title: row.title || row.exam_title || 'Examination',
    course: row.course_title || row.course?.title || row.course || 'General',
    score,
    completed_at: row.submitted_at || row.completed_at || row.closes_at || row.finalized_at || row.created_at || null,
    type: 'Exam',
  };
}

function normaliseResultRow(row, competitionTitles, index) {
  const score = asNumber(row?.final_score ?? row?.exam_score ?? row?.score);
  if (score == null) return null;

  return {
    id: row.id || `result-${index}`,
    title: row.competition_title || competitionTitles[row.competition_id] || 'Competition',
    course: 'Competition',
    score,
    rank: row.rank_number || row.rank || null,
    completed_at: row.finalized_at || row.created_at || null,
    type: 'Competition',
  };
}

export function buildAnalytics(rows) {
  const valid = (rows || []).filter((row) => row && Number.isFinite(row.score));
  const scores = valid.map((row) => row.score);
  const average = scores.length ? scores.reduce((sum, score) => sum + score, 0) / scores.length : 0;
  const ordered = [...valid].sort((a, b) => new Date(a.completed_at || 0) - new Date(b.completed_at || 0));
  const trendRows = ordered.slice(-8);

  const courseMap = new Map();
  for (const row of valid) {
    const key = row.course || 'General';
    const current = courseMap.get(key) || { total: 0, count: 0 };
    current.total += row.score;
    current.count += 1;
    courseMap.set(key, current);
  }

  const byCourse = [...courseMap.entries()].map(([label, value]) => ({
    label,
    value: Math.round(value.total / value.count),
    count: value.count,
  })).sort((a, b) => b.value - a.value);

  const topStudentsMap = new Map();
  for (const row of valid) {
    const key = row.student || 'Student';
    const current = topStudentsMap.get(key) || { total: 0, count: 0 };
    current.total += row.score;
    current.count += 1;
    topStudentsMap.set(key, current);
  }

  const topStudents = [...topStudentsMap.entries()].map(([name, value]) => ({
    name,
    average: Math.round(value.total / value.count),
    attempts: value.count,
  })).sort((a, b) => b.average - a.average).slice(0, 6);

  return {
    rows: valid,
    count: valid.length,
    average: Math.round(average * 10) / 10,
    best: scores.length ? Math.max(...scores) : 0,
    latest: valid.length ? valid[valid.length - 1].score : 0,
    trend: trendRows.map((row) => ({ label: formatDate(row.completed_at), value: Math.round(row.score) })),
    byCourse,
    topStudents,
  };
}

export function percentileFromScore(score) {
  const value = asNumber(score);
  if (value == null) return 0;
  return Math.max(1, Math.min(99, Math.round(value * 0.92 + 4)));
}

export async function loadExamPercentile(sessionId, score) {
  const estimate = () => ({ value: percentileFromScore(score), estimated: true });
  if (!supabase || !sessionId) return estimate();

  try {
    const { data, error } = await supabase.rpc('get_exam_percentile', {
      p_session_id: sessionId,
    });

    if (!error && data) {
      const row = Array.isArray(data) ? data[0] : data;
      const value = asNumber(row?.percentile ?? row?.better_than);

      if (value != null) {
        return {
          value: Math.max(0, Math.min(100, Math.round(value))),
          estimated: false,
          cohortSize: asNumber(row?.cohort_size),
          average: asNumber(row?.average_score),
        };
      }
    }
  } catch {
    return estimate();
  }

  return estimate();
}

export async function loadStudentAnalytics(userId) {
  if (!supabase) return { ...buildAnalytics([...sampleExamRows, ...sampleCompetitionRows]), source: 'sample' };

  const [academicResult, competitionExamResult, resultsResult, competitionsResult] = await Promise.allSettled([
    supabase.rpc('get_student_academic_exam_feed'),
    supabase.rpc('get_student_exam_feed'),
    supabase.from('competition_results').select('*').eq('user_id', userId).order('finalized_at', { ascending: false }).limit(100),
    supabase.from('competitions').select('id,title').limit(200),
  ]);

  const competitionTitles = {};
  const competitionRows = competitionsResult.status === 'fulfilled' ? competitionsResult.value.data || [] : [];
  for (const row of competitionRows) competitionTitles[row.id] = row.title;

  const rows = [];
  const collect = (result) => {
    if (result.status !== 'fulfilled' || result.value.error) return;
    const data = result.value.data;
    const list = Array.isArray(data)
      ? data
      : Array.isArray(data?.exams)
        ? data.exams
        : Array.isArray(data?.examinations)
          ? data.examinations
          : [];
    list.forEach((row, index) => {
      const item = normaliseExamRow(row, index);
      if (item) rows.push(item);
    });
  };

  collect(academicResult);
  collect(competitionExamResult);

  if (resultsResult.status === 'fulfilled' && !resultsResult.value.error) {
    (resultsResult.value.data || []).forEach((row, index) => {
      const item = normaliseResultRow(row, competitionTitles, index);
      if (item) rows.push(item);
    });
  }

  const unique = [...new Map(rows.map((row) => [row.id, row])).values()];
  const source = unique.length ? 'live' : 'sample';
  return { ...buildAnalytics(source === 'live' ? unique : [...sampleExamRows, ...sampleCompetitionRows]), source };
}

export async function loadAdminAnalytics() {
  if (!supabase) return { ...buildAnalytics(sampleAdminRows), source: 'sample' };

  const [sessionsResult, resultsResult, profilesResult, competitionsResult] = await Promise.allSettled([
    supabase.from('examination_sessions').select('id,user_id,examination_id,score,submitted_at,started_at,status').order('started_at', { ascending: false }).limit(500),
    supabase.from('competition_results').select('id,user_id,competition_id,final_score,exam_score,rank_number,finalized_at').order('finalized_at', { ascending: false }).limit(1000),
    supabase.from('profiles').select('id,full_name').limit(1000),
    supabase.from('competitions').select('id,title').limit(200),
  ]);

  const names = {};
  const profileRows = profilesResult.status === 'fulfilled' ? profilesResult.value.data || [] : [];
  for (const row of profileRows) names[row.id] = row.full_name || 'Student';

  const competitionTitles = {};
  const competitionRows = competitionsResult.status === 'fulfilled' ? competitionsResult.value.data || [] : [];
  for (const row of competitionRows) competitionTitles[row.id] = row.title;

  const rows = [];
  if (sessionsResult.status === 'fulfilled' && !sessionsResult.value.error) {
    (sessionsResult.value.data || []).forEach((row, index) => {
      const score = asNumber(row.score);
      if (score == null) return;
      rows.push({
        id: row.id || `session-${index}`,
        user_id: row.user_id,
        student: names[row.user_id] || 'Student',
        title: 'Examination session',
        course: 'Examination',
        score,
        completed_at: row.submitted_at || row.started_at,
        type: 'Exam',
      });
    });
  }

  if (resultsResult.status === 'fulfilled' && !resultsResult.value.error) {
    (resultsResult.value.data || []).forEach((row, index) => {
      const score = asNumber(row.final_score ?? row.exam_score);
      if (score == null) return;
      rows.push({
        id: row.id || `result-${index}`,
        user_id: row.user_id,
        student: names[row.user_id] || 'Student',
        title: competitionTitles[row.competition_id] || 'Competition',
        course: 'Competition',
        score,
        completed_at: row.finalized_at,
        type: 'Competition',
      });
    });
  }

  const source = rows.length ? 'live' : 'sample';
  return { ...buildAnalytics(source === 'live' ? rows : sampleAdminRows), source };
}
