import { supabase } from './supabase.js';

export const COMPETITION_UPLOAD_BUCKET = 'competition-uploads';
export const COMPETITION_UPLOAD_ACCEPT = [
  '.pdf', '.docx', '.pptx', '.csv', '.json', '.txt',
  'image/jpeg', 'image/png', 'image/webp',
].join(',');
export const MAX_COMPETITION_UPLOAD_BYTES = 100 * 1024 * 1024;

export const COMPETITION_DELIVERY = {
  ONLINE: 'online',
};

export function isOnlineCompetition(competition) {
  return !competition?.delivery_mode || competition.delivery_mode === COMPETITION_DELIVERY.ONLINE;
}

export function assertOnlineCompetition(competition) {
  if (!isOnlineCompetition(competition)) {
    throw new Error('Competitions are online-only. Offline practice belongs in Examinations.');
  }
}

function safeFileName(name) {
  return String(name || 'upload')
    .replace(/[^A-Za-z0-9._-]/g, '_')
    .slice(-120) || 'upload';
}

export function validateCompetitionUpload(file) {
  if (!file) return 'Choose a file to upload.';
  if (file.size < 1) return 'The file is empty.';
  if (file.size > MAX_COMPETITION_UPLOAD_BYTES) return 'Competition uploads must be smaller than 100 MB.';
  return null;
}

/**
 * Online competition sources are uploaded to Supabase Storage and recorded in
 * competition_imports. Offline examinations never use this path.
 */
export async function uploadCompetitionSource({ competitionId, file, userId }) {
  const validation = validateCompetitionUpload(file);
  if (validation) throw new Error(validation);
  if (!competitionId) throw new Error('Choose a competition before uploading.');
  if (!supabase) throw new Error('Supabase is not configured.');

  const objectPath = `${competitionId}/${crypto.randomUUID()}-${safeFileName(file.name)}`;

  const { error: uploadError } = await supabase.storage
    .from(COMPETITION_UPLOAD_BUCKET)
    .upload(objectPath, file, {
      contentType: file.type || 'application/octet-stream',
      upsert: false,
    });

  if (uploadError) throw uploadError;

  const { data, error } = await supabase
    .from('competition_imports')
    .insert({
      competition_id: competitionId,
      uploaded_by: userId,
      file_name: file.name,
      object_path: objectPath,
      mime_type: file.type || null,
      size_bytes: file.size,
    })
    .select('*')
    .single();

  if (error) {
    await supabase.storage.from(COMPETITION_UPLOAD_BUCKET).remove([objectPath]);
    throw error;
  }

  return data;
}

export async function listCompetitionImports(competitionId) {
  if (!supabase || !competitionId) return [];

  const { data, error } = await supabase
    .from('competition_imports')
    .select('*')
    .eq('competition_id', competitionId)
    .order('created_at', { ascending: false });

  if (error) throw error;
  return data || [];
}

export async function deleteCompetitionImport(row) {
  if (!supabase || !row) return;

  if (row.object_path) {
    await supabase.storage.from(COMPETITION_UPLOAD_BUCKET).remove([row.object_path]);
  }

  const { error } = await supabase.from('competition_imports').delete().eq('id', row.id);
  if (error) throw error;
}
