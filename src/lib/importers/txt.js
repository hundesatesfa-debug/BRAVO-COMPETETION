const QUESTION_START = /^\s*(\d{1,3})[.)]\s+(.+)$/;
const OPTION_LINE = /^\s*\(?([A-Ha-h])\)?[.):\-\]]\s*(.+)$/;
const ANSWER_LINE = /^\s*(?:answer|ans|correct(?:\s*answer)?)\s*[:\-]\s*(.+)$/i;
const EXPLANATION_LINE = /^\s*(?:explanation|reason|why|note)\s*[:\-]\s*(.+)$/i;
const DIFFICULTY_LINE = /^\s*(?:difficulty|level)\s*[:\-]\s*(.+)$/i;

function splitBlocks(text) {
  const lines = String(text || '')
    .replace(/\r\n?/g, '\n')
    .replace(/\u00a0/g, ' ')
    .split('\n');

  const blocks = [];
  let current = [];

  const flush = () => {
    if (current.length) blocks.push(current);
    current = [];
  };

  for (const line of lines) {
    if (!line.trim()) {
      flush();
      continue;
    }

    if (QUESTION_START.test(line) && current.some((entry) => entry.trim())) {
      flush();
    }

    current.push(line);
  }

  flush();
  return blocks;
}

function blockToQuestion(lines) {
  const question = {
    prompt: '',
    choices: [],
    answer: '',
    explanation: '',
    difficulty: '',
  };

  const promptParts = [];
  let stage = 'prompt';

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;

    const answerMatch = line.match(ANSWER_LINE);
    if (answerMatch) {
      question.answer = answerMatch[1].trim();
      stage = 'after';
      continue;
    }

    const explanationMatch = line.match(EXPLANATION_LINE);
    if (explanationMatch) {
      question.explanation = explanationMatch[1].trim();
      stage = 'after';
      continue;
    }

    const difficultyMatch = line.match(DIFFICULTY_LINE);
    if (difficultyMatch) {
      question.difficulty = difficultyMatch[1].trim();
      continue;
    }

    const optionMatch = line.match(OPTION_LINE);
    if (optionMatch && (stage === 'prompt' || stage === 'options')) {
      stage = 'options';
      question.choices.push(optionMatch[2].trim());
      continue;
    }

    if (stage === 'prompt') {
      const numbered = line.match(QUESTION_START);
      promptParts.push(numbered ? numbered[2].trim() : line);
    } else if (stage === 'options' && line.includes('|')) {
      question.choices.push(...line.split('|').map((entry) => entry.trim()).filter(Boolean));
    }
  }

  question.prompt = promptParts.join(' ').trim();

  // A question written on one line: "Prompt? A) one B) two C) three Answer: A"
  if (!question.choices.length) {
    const inline = question.prompt.match(/\s([A-H])\)\s+(.+?)(?=\s[A-H]\)|$)/g);
    if (inline?.length) {
      question.choices = inline.map((entry) => entry.replace(/^\s*[A-H]\)\s*/, '').trim());
      question.prompt = question.prompt.split(/\s[A-H]\)\s+/)[0].trim();
    }
  }

  return question.prompt && question.choices.length >= 2 ? question : null;
}

export function txtToQuestions(text) {
  return splitBlocks(text).map(blockToQuestion).filter(Boolean);
}
