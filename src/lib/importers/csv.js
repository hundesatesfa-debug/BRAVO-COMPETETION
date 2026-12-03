import { CHOICE_IDS } from './normalize.js';

/**
 * Small RFC-4180 style CSV reader: quoted fields, escaped quotes, CRLF and
 * embedded newlines. Avoids pulling a dependency into the offline bundle.
 */
export function parseCsvRows(text) {
  const rows = [];
  let row = [];
  let field = '';
  let inQuotes = false;

  const source = String(text || '').replace(/^\uFEFF/, '');

  for (let index = 0; index < source.length; index += 1) {
    const char = source[index];

    if (inQuotes) {
      if (char === '"') {
        if (source[index + 1] === '"') {
          field += '"';
          index += 1;
        } else {
          inQuotes = false;
        }
      } else {
        field += char;
      }
      continue;
    }

    if (char === '"') {
      inQuotes = true;
    } else if (char === ',') {
      row.push(field);
      field = '';
    } else if (char === '\n') {
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else if (char !== '\r') {
      field += char;
    }
  }

  if (field.length || row.length) {
    row.push(field);
    rows.push(row);
  }

  return rows.filter((entry) => entry.some((value) => value.trim() !== ''));
}

const HEADER_ALIASES = {
  prompt: ['question', 'prompt', 'question_text', 'q', 'text', 'item'],
  choices: ['choices', 'options', 'alternatives'],
  answer: ['answer', 'correct', 'correct_answer', 'correct_choice', 'key'],
  explanation: ['explanation', 'rationale', 'reason', 'note'],
  difficulty: ['difficulty', 'level'],
};

function canonicalHeader(value) {
  return String(value || '').trim().toLowerCase().replace(/[\s-]+/g, '_');
}

function headerIndex(headers, aliases) {
  return headers.findIndex((header) => aliases.includes(canonicalHeader(header)));
}

function choiceIndex(headers, choiceId) {
  const id = choiceId.toLowerCase();
  return headers.findIndex((header) => {
    const key = canonicalHeader(header);
    return key === id
      || key === `option_${id}`
      || key === `choice_${id}`
      || key === `answer_${id}`
      || key === `option${id}`;
  });
}

export function csvRowsToQuestions(text) {
  const rows = parseCsvRows(text);
  if (!rows.length) return [];

  const headers = rows[0];
  const hasHeader = headerIndex(headers, HEADER_ALIASES.prompt) !== -1;
  const body = hasHeader ? rows.slice(1) : rows;

  const promptAt = hasHeader ? headerIndex(headers, HEADER_ALIASES.prompt) : 0;
  const choicesAt = hasHeader ? headerIndex(headers, HEADER_ALIASES.choices) : -1;
  const answerAt = hasHeader ? headerIndex(headers, HEADER_ALIASES.answer) : -1;
  const explanationAt = hasHeader ? headerIndex(headers, HEADER_ALIASES.explanation) : -1;
  const difficultyAt = hasHeader ? headerIndex(headers, HEADER_ALIASES.difficulty) : -1;
  const choiceColumns = CHOICE_IDS.map((id) => (hasHeader ? choiceIndex(headers, id) : -1));

  return body.map((values) => {
    const get = (index) => (index >= 0 ? values[index] : '');

    let choices;
    if (choicesAt >= 0) {
      choices = String(get(choicesAt)).split('|').map((entry) => entry.trim()).filter(Boolean);
    } else if (!hasHeader) {
      choices = values.slice(1, 5).map((entry) => entry.trim()).filter(Boolean);
    } else {
      choices = choiceColumns.map(get).map((entry) => String(entry || '').trim()).filter(Boolean);
    }

    return {
      prompt: get(promptAt),
      choices,
      answer: hasHeader ? get(answerAt) : values[5],
      explanation: get(explanationAt),
      difficulty: get(difficultyAt),
    };
  });
}
