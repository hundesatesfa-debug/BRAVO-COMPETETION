function firstArray(value) {
  if (Array.isArray(value)) return value;
  if (!value || typeof value !== 'object') return null;
  if (Array.isArray(value.questions)) return value.questions;
  if (Array.isArray(value.items)) return value.items;
  if (Array.isArray(value.data)) return value.data;
  if (value.exam && typeof value.exam === 'object') return firstArray(value.exam);
  return null;
}

export function jsonToQuestions(text) {
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (error) {
    throw new Error(`The JSON file is not valid: ${error.message}`);
  }

  const rows = firstArray(parsed);
  if (!rows) {
    throw new Error('The JSON file must contain an array of questions or a "questions" array.');
  }

  return rows;
}
