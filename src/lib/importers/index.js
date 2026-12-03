import { csvRowsToQuestions } from './csv.js';
import { jsonToQuestions } from './json.js';
import { normalizeQuestions, suggestedDurationSeconds } from './normalize.js';
import { txtToQuestions } from './txt.js';

export const IMPORT_FORMATS = [
  { id: 'pdf', label: 'PDF', accept: '.pdf', mimeTypes: ['application/pdf'] },
  { id: 'txt', label: 'Text', accept: '.txt', mimeTypes: ['text/plain'] },
  { id: 'csv', label: 'CSV', accept: '.csv', mimeTypes: ['text/csv', 'application/vnd.ms-excel'] },
  { id: 'json', label: 'JSON', accept: '.json', mimeTypes: ['application/json'] },
];

export const IMPORT_ACCEPT = IMPORT_FORMATS.map((format) => format.accept).join(',');

export function detectImportFormat(file) {
  const extension = String(file?.name || '').split('.').pop()?.toLowerCase();
  const byExtension = IMPORT_FORMATS.find((format) => format.accept === `.${extension}`);
  if (byExtension) return byExtension.id;

  const byMime = IMPORT_FORMATS.find((format) => format.mimeTypes.includes(file?.type));
  return byMime?.id || null;
}

/**
 * Converts a question sheet into the app's question contract.
 * PDFs are extracted in the browser; nothing is uploaded for an offline exam.
 */
export async function parseQuestionSheet(file, { format = null, onProgress } = {}) {
  if (!file) throw new Error('Choose a question sheet to import.');

  const sourceType = format || detectImportFormat(file);
  if (!sourceType) {
    throw new Error('Unsupported file type. Use PDF, TXT, CSV, or JSON.');
  }

  const warnings = [];
  let rows = [];

  if (sourceType === 'pdf') {
    const { pdfToText } = await import('./pdf.js');
    const text = await pdfToText(file, { onProgress });
    rows = txtToQuestions(text);
  } else {
    const text = await file.text();

    if (sourceType === 'csv') rows = csvRowsToQuestions(text);
    else if (sourceType === 'json') rows = jsonToQuestions(text);
    else rows = txtToQuestions(text);
  }

  const result = normalizeQuestions(rows, { warnings });

  if (!result.questions.length) {
    warnings.push('No complete questions were found. Check that each question has four choices and a clear answer.');
  }

  return {
    sourceType,
    sourceFileName: file.name,
    questions: result.questions,
    warnings: result.warnings,
    durationSeconds: suggestedDurationSeconds(result.questions),
  };
}

export { normalizeQuestions, suggestedDurationSeconds } from './normalize.js';
