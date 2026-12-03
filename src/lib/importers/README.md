# Question sheet formats

`parseQuestionSheet(file)` accepts `.pdf`, `.txt`, `.csv`, and `.json` and
returns:

```js
{
  sourceType: 'pdf' | 'txt' | 'csv' | 'json',
  sourceFileName: string,
  questions: [{
    prompt: string,
    choices: [{ id: 'A' | 'B' | ..., text: string }],
    correctChoiceId: string,
    explanation: string | null,
    difficulty: 'introductory' | 'standard' | 'advanced'
  }],
  warnings: string[],
  durationSeconds: number
}
```

## CSV

Header row recommended. Recognised headers:

```
question, option_a, option_b, option_c, option_d, answer, explanation, difficulty
```

- `question` / `prompt` / `text`
- `option_a` … `option_h` / `choice_a` … / `a` … / a single `choices` column
  separated by `|`
- `answer` / `correct` / `key` (letter, 1-based number, or exact choice text)
- `explanation`, `difficulty` (optional)

Without a header, the reader assumes:
`question, choice A, choice B, choice C, choice D, answer`.

## TXT

```
1. Which planet is known as the Red Planet?
A) Earth
B) Mars
C) Venus
D) Jupiter
Answer: B
Explanation: Iron oxide gives Mars its colour.
```

Blank lines or a new `1.` / `2)` line start the next question. Options may use
`A)`, `A.`, `(A)`, `A:`; answers may be a letter, number, or the exact text.

## JSON

Either an array or an object with a `questions` array:

```json
{
  "questions": [
    {
      "question": "Largest ocean?",
      "choices": ["Atlantic", "Pacific", "Indian", "Arctic"],
      "answer": "B",
      "explanation": "Optional",
      "difficulty": "standard"
    }
  ]
}
```

`prompt`, `options`, `correctChoiceId`, and `choices: [{ id, text }]` are also
accepted.

## PDF

Text is extracted in the browser with `pdfjs-dist`, then parsed with the TXT
rules. Scanned PDFs without a text layer are not supported; the parser returns
a warning instead of silently producing empty questions.
