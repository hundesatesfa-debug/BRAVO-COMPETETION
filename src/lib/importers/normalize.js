export const CHOICE_IDS = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];
export const DIFFICULTIES = ['introductory', 'standard', 'advanced'];

function asText(value) {
  return typeof value === 'string' ? value.trim() : value == null ? '' : String(value).trim();
}

function choiceIdAt(index) {
  return CHOICE_IDS[index] || String(index + 1);
}

export function normalizeChoices(value) {
  if (Array.isArray(value)) {
    return value
      .map((choice, index) => {
        if (choice && typeof choice === 'object') {
          const text = asText(choice.text ?? choice.label ?? choice.value ?? choice.choice);
          return text ? { id: asText(choice.id) || choiceIdAt(index), text } : null;
        }
        const text = asText(choice);
        return text ? { id: choiceIdAt(index), text } : null;
      })
      .filter(Boolean);
  }

  if (typeof value === 'string') {
    const parts = value.includes('|') ? value.split('|') : value.split(/\s*;\s*/);
    return normalizeChoices(parts);
  }

  return [];
}

function resolveCorrectChoice(answer, choices) {
  const value = asText(answer);
  if (!value || !choices.length) return null;

  const upper = value.toUpperCase();
  const byId = choices.find((choice) => choice.id.toUpperCase() === upper);
  if (byId) return byId.id;

  const letterMatch = upper.match(/^([A-H])(?:[.)\s:-]|$)/);
  if (letterMatch) {
    const byLetter = choices.find((choice) => choice.id.toUpperCase() === letterMatch[1]);
    if (byLetter) return byLetter.id;
  }

  if (/^\d+$/.test(value)) {
    const index = Number(value) - 1;
    if (index >= 0 && index < choices.length) return choices[index].id;
  }

  const byText = choices.find((choice) => choice.text.toLowerCase() === value.toLowerCase());
  return byText?.id || null;
}

/**
 * Accepts the many shapes produced by CSV, JSON, TXT and PDF extraction and
 * returns the single shape the rest of the app consumes.
 */
export function normalizeQuestion(raw) {
  const prompt = asText(raw.prompt ?? raw.question ?? raw.text ?? raw.title ?? raw.question_text);
  const choices = normalizeChoices(raw.choices ?? raw.options ?? raw.answers);
  const correctChoiceId = resolveCorrectChoice(
    raw.correctChoiceId ?? raw.correct_choice_id ?? raw.correct ?? raw.answer ?? raw.correct_answer,
    choices,
  );

  if (!prompt || choices.length < 2 || !correctChoiceId) return null;

  const difficultyValue = asText(raw.difficulty).toLowerCase();
  const difficulty = DIFFICULTIES.includes(difficultyValue) ? difficultyValue : 'standard';

  return {
    prompt,
    choices,
    correctChoiceId,
    explanation: asText(raw.explanation ?? raw.reason) || null,
    difficulty,
  };
}

export function normalizeQuestions(rows, { warnings = [] } = {}) {
  const questions = [];
  const skipped = [];

  (Array.isArray(rows) ? rows : []).forEach((row, index) => {
    const question = normalizeQuestion(row || {});
    if (question) {
      questions.push(question);
    } else {
      skipped.push(index + 1);
    }
  });

  if (skipped.length) {
    warnings.push(
      `Skipped ${skipped.length} incomplete question${skipped.length === 1 ? '' : 's'} (missing prompt, choices, or answer).`,
    );
  }

  return { questions, warnings, skipped };
}

export function suggestedDurationSeconds(questions, secondsPerQuestion = 40) {
  return Math.max(60, questions.length * secondsPerQuestion);
}
