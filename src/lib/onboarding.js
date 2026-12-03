import { normalizeLevelId, trackForLevel } from './academic.js';
import { supabase } from './supabase.js';

const LOCAL_KEY_PREFIX = 'bravo-onboarding:';
const OFFLINE_PROFILE_PREFIX = 'bravo-offline-profile:';

function localKey(userId) {
  return `${LOCAL_KEY_PREFIX}${userId}`;
}

export function readLocalOnboarding(userId) {
  if (!userId) return false;
  try {
    return localStorage.getItem(localKey(userId)) === 'complete';
  } catch {
    return false;
  }
}

export function markLocalOnboarding(userId) {
  if (!userId) return;
  try {
    localStorage.setItem(localKey(userId), 'complete');
  } catch {
    // Storage can be disabled; the database flag is the source of truth.
  }
}

function patchOfflineProfile(userId, patch) {
  if (!userId) return;
  try {
    const key = `${OFFLINE_PROFILE_PREFIX}${userId}`;
    const cached = JSON.parse(localStorage.getItem(key) || 'null');
    if (!cached?.profile) return;
    localStorage.setItem(key, JSON.stringify({
      ...cached,
      profile: { ...cached.profile, ...patch },
    }));
  } catch {
    // Best effort only.
  }
}

/**
 * True only when the profile explicitly says onboarding is incomplete.
 * A missing column (older deployment) or an admin account never blocks.
 */
export function needsOnboarding(account) {
  if (!account || account.role === 'admin') return false;

  const profile = account.profile || {};
  if (profile.onboarding_completed === true) return false;
  if (readLocalOnboarding(account.user?.id)) return false;

  return profile.onboarding_completed === false;
}

export function onboardingPatch(levelId, { university = null } = {}) {
  const level = normalizeLevelId(levelId);
  if (!level) throw new Error('Choose a valid academic level.');

  const track = trackForLevel(level);
  const patch = {
    academic_level: level,
    academic_level_id: level,
    academic_track: track,
    onboarding_completed: true,
  };

  if (track === 'university' && university) patch.university = university;

  return { level, track, patch };
}

/**
 * Persists the one-time track/grade choice. The local marker is written even
 * when the network or the new columns are unavailable, so the learner is never
 * trapped in onboarding while offline.
 */
export async function completeOnboarding(account, { levelId, university = null } = {}) {
  const userId = account?.user?.id;
  const { level, track, patch } = onboardingPatch(levelId, { university });

  markLocalOnboarding(userId);
  patchOfflineProfile(userId, {
    academic_level: level,
    academic_level_id: level,
    academic_track: track,
    onboarding_completed: true,
    ...(patch.university ? { university: patch.university } : {}),
  });

  if (!supabase || !userId) {
    return { level, track, persisted: false, offline: true };
  }

  // Production stores academic_level_id as bigint while the clean schema uses
  // a text code. The RPC resolves the code server-side and only writes columns
  // that exist, so the browser never has to know which shape it is talking to.
  const { data, error } = await supabase.rpc('set_my_academic_level', {
    p_level: level,
    p_university: patch.university || null,
  });

  if (!error) {
    return { level, track, persisted: true, offline: false, data };
  }

  // PGRST202 / 42883: the rebuild migration has not been applied yet. Keep the
  // old table contract for a clean, pre-migration deployment.
  if (error.code === 'PGRST202' || error.code === '42883') {
    const { error: fallbackError } = await supabase
      .from('profiles')
      .update(patch)
      .eq('id', userId);

    if (!fallbackError) {
      return { level, track, persisted: true, offline: false };
    }

    // 42703 = undefined_column. Fall back to the pre-migration contract so a
    // deployment that has not run the migration still saves the grade.
    if (fallbackError.code === '42703') {
      const { error: legacyError } = await supabase
        .from('profiles')
        .update({ academic_level: level, academic_level_id: level })
        .eq('id', userId);

      return {
        level,
        track,
        persisted: !legacyError,
        offline: Boolean(legacyError),
        error: legacyError || null,
      };
    }

    return { level, track, persisted: false, offline: true, error: fallbackError };
  }

  return { level, track, persisted: false, offline: true, error };
}
