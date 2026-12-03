import { normalizeLevelId, trackForLevel } from './academic.js';

export const ALL_GRADES = 'all_grades';

export const MATERIAL_SCOPES = [
  { id: 'all', label: 'All Materials' },
  { id: 'own', label: 'My Own Files' },
  { id: 'others', label: "Others' Materials" },
];

export function materialOwnerId(item) {
  return item?.owner_id || item?.ownerId || item?.created_by || item?.createdBy || null;
}

export function materialLevel(item) {
  return item?.academic_level || item?.academicLevel || item?.level || null;
}

export function materialTrack(item) {
  return item?.academic_track || item?.academicTrack || trackForLevel(materialLevel(item));
}

export function normalizeMaterial(item, { source = 'shared' } = {}) {
  return {
    id: item.id,
    title: item.title || item.file_name || 'Untitled material',
    description: item.description || '',
    fileName: item.file_name || item.fileName || '',
    mimeType: item.mime_type || item.mimeType || '',
    sizeBytes: item.size_bytes ?? item.sizeBytes ?? 0,
    objectPath: item.object_path || item.objectPath || null,
    ownerId: materialOwnerId(item),
    level: materialLevel(item),
    track: materialTrack(item),
    visibility: item.visibility || (source === 'course' ? 'course' : 'shared'),
    active: item.active !== false,
    source,
    createdAt: item.created_at || item.createdAt || null,
    raw: item,
  };
}

/**
 * Shared filter used by the workspace, Study Room and admin views so the same
 * rules apply everywhere:
 *   All Materials / My Own Files / Others' Materials
 *   All Grades (Grade 9-12 & Freshman) or a single level
 */
export function filterMaterials(materials, {
  scope = 'all',
  userId = null,
  level = ALL_GRADES,
  track = null,
} = {}) {
  const normalizedLevel = level && level !== ALL_GRADES ? normalizeLevelId(level) : null;

  return materials.filter((material) => {
    if (material.active === false) return false;

    const owner = materialOwnerId(material);

    if (scope === 'own' && owner !== userId) return false;
    if (scope === 'others' && (!owner || owner === userId)) return false;
    if (scope === 'others' && material.visibility && material.visibility !== 'shared') return false;
    if (scope === 'all' && owner && owner !== userId && material.visibility === 'private') return false;

    if (normalizedLevel) {
      const itemLevel = normalizeLevelId(materialLevel(material));
      if (itemLevel && itemLevel !== normalizedLevel) return false;
    }

    if (track) {
      const itemTrack = materialTrack(material);
      if (itemTrack && itemTrack !== track) return false;
    }

    return true;
  });
}

export function gradeFilterOptions(levels = []) {
  return [
    { id: ALL_GRADES, label: 'All Grades' },
    ...levels.map((level) => ({
      id: normalizeLevelId(level.id) || level.id,
      label: level.name || level.id,
      track: level.track || trackForLevel(level.id),
    })),
  ];
}
