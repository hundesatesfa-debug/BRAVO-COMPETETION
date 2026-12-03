import { supabase } from './supabase.js';
import { trackForLevel } from './academic.js';

const STORAGE_PREFIX = 'bravo-offline-exams:';

function storageKey(userId) {
  return `${STORAGE_PREFIX}${userId}`;
}

function readLocal(userId) {
  if (!userId) return [];
  try {
    const value = JSON.parse(localStorage.getItem(storageKey(userId)) || '[]');
    return Array.isArray(value) ? value : [];
  } catch {
    return [];
  }
}

function writeLocal(userId, exams) {
  if (!userId) return;
  try {
    localStorage.setItem(storageKey(userId), JSON.stringify(exams));
  } catch {
    // Quota or disabled storage: the server copy is still authoritative.
  }
}

function newId() {
  return typeof crypto !== 'undefined' && crypto.randomUUID
    ? crypto.randomUUID()
    : `local-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

export function buildOfflineExamDraft({
  title,
  questions = [],
  durationSeconds,
  levelId = null,
  universityId = null,
  sourceType = 'manual',
  sourceFileName = null,
}) {
  return {
    title: String(title || '').trim() || 'Imported examination',
    description: null,
    academic_track: trackForLevel(levelId),
    academic_level: levelId || null,
    university_id: universityId || null,
    duration_seconds: durationSeconds ?? Math.max(60, questions.length * 40),
    question_count: questions.length,
    source_type: sourceType,
    source_file_name: sourceFileName,
    status: 'ready',
  };
}

/**
 * Saves an imported examination locally first (offline-first), then mirrors it
 * to Supabase when the new tables are available. The client-generated id keeps
 * both copies aligned.
 */
export async function saveOfflineExamination(userId, draft, questions = []) {
  const examId = newId();
  const now = new Date().toISOString();
  const questionRows = questions.map((question, index) => ({
    id: newId(),
    examination_id: examId,
    position: index + 1,
    prompt: question.prompt,
    choices: question.choices,
    correct_choice_id: question.correctChoiceId,
    explanation: question.explanation || null,
    difficulty: question.difficulty || 'standard',
  }));

  const localExam = {
    id: examId,
    owner_id: userId,
    ...draft,
    created_at: now,
    questions: questionRows,
  };

  writeLocal(userId, [localExam, ...readLocal(userId)]);

  if (!supabase || !userId) {
    return { exam: localExam, persisted: false, offline: true };
  }

  const { error: examError } = await supabase
    .from('offline_examinations')
    .insert({ id: examId, owner_id: userId, ...draft });

  if (examError) {
    return { exam: localExam, persisted: false, offline: true, error: examError };
  }

  if (questionRows.length) {
    const { error: questionError } = await supabase
      .from('offline_exam_questions')
      .insert(questionRows);

    if (questionError) {
      return { exam: localExam, persisted: false, offline: true, error: questionError };
    }
  }

  return { exam: localExam, persisted: true, offline: false };
}

export async function loadOfflineExaminations(userId) {
  const local = readLocal(userId);
  if (!supabase || !userId) return local;

  const { data, error } = await supabase
    .from('offline_examinations')
    .select('*, offline_exam_questions(*)')
    .eq('owner_id', userId)
    .order('created_at', { ascending: false });

  if (error || !data) return local;

  const merged = new Map(local.map((exam) => [exam.id, exam]));
  for (const exam of data) {
    merged.set(exam.id, {
      ...exam,
      questions: exam.offline_exam_questions || [],
    });
  }

  const result = [...merged.values()].sort(
    (a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime(),
  );

  writeLocal(userId, result);
  return result;
}

export async function deleteOfflineExamination(userId, examId) {
  writeLocal(userId, readLocal(userId).filter((exam) => exam.id !== examId));

  if (!supabase || !userId) return { deleted: true, offline: true };

  const { error } = await supabase
    .from('offline_examinations')
    .delete()
    .eq('id', examId)
    .eq('owner_id', userId);

  return { deleted: !error, error };
}

export async function saveOfflineAttempt(userId, examId, {
  answers = {},
  score = null,
  correctCount = null,
  startedAt = new Date().toISOString(),
  completedAt = new Date().toISOString(),
} = {}) {
  if (!supabase || !userId) return { persisted: false, offline: true };

  const { error } = await supabase.from('offline_exam_attempts').insert({
    examination_id: examId,
    user_id: userId,
    started_at: startedAt,
    completed_at: completedAt,
    score,
    correct_count: correctCount,
    answers,
  });

  return { persisted: !error, error };
}
