// Dumps the extension's verdicts on card endings (the `last4` field) so the
// Swift side can be checked against it input by input:
// - `valid`: the stored-value check (engine validator and LAST4_RE agree first).
// - `editor`: what the card editor does at Save (checkLastDigitsInput).
// Run: ios/scripts/ts-parity.sh. Every input is made up; never real digits.
// Invisible characters are written as \u escapes, here and in the JSON.
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cards from '../../../data/cards.json';
import { validateCardsFile } from '../../../src/engine';
import { checkLastDigitsInput, LAST4_RE } from '../../../src/shared/state';

const INPUTS = [
  '1234',
  '12345',
  '0000',
  '00000',
  '123',
  '123456',
  '1234567',
  '',
  '   ',
  '12a45',
  '12 45',
  '12-34',
  ' 1234',
  '1234 ',
  '\t1234\r\n',
  '1234\n',
  ' 1234', // no-break space: not trimmed on either side
  '﻿1234', // byte order mark
  '٣٤٥٦', // Arabic-Indic digits
  '１２３４', // full-width digits
  '1234́', // combining acute accent on the last digit
  '1234️', // emoji variation selector
  '1⃣234', // combining keycap
  '12​34', // zero-width space
  '0000 1111 2222 3333', // a pasted card number (made up)
  '0000-1111-2222-3333',
  'Visa ending in 1234 exp 12/27',
  'ending 0001',
];

/** JSON with every non-ASCII character as a \u escape, so nothing invisible hides in the file. */
function asciiJson(value: unknown): string {
  return JSON.stringify(value, null, 2).replace(/[\u007f-￿]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
}

test('dump extension verdicts on card endings', () => {
  const out = INPUTS.map((input) => {
    const file = structuredClone(cards) as unknown as { cards: Record<string, unknown>[] };
    file.cards[0]!.last4 = input;
    const valid = validateCardsFile(file).ok;
    expect(LAST4_RE.test(input), JSON.stringify(input)).toBe(valid);
    return { input, valid, editor: checkLastDigitsInput(input) };
  });
  expect(out.filter((c) => c.valid).map((c) => c.input)).toEqual(['1234', '12345', '0000', '00000']);
  // The editor keeps only 4 or 5 ASCII digits, so anything it stores also passes the stored-value check.
  for (const c of out) if (c.editor.digits !== null) expect(LAST4_RE.test(c.editor.digits)).toBe(true);
  // A pasted card number is refused, never cut to its first 5 digits.
  for (const input of ['0000 1111 2222 3333', '0000-1111-2222-3333', 'Visa ending in 1234 exp 12/27', '123456']) {
    expect(out.find((c) => c.input === input)?.editor).toEqual({ digits: null, error: expect.stringContaining('more than 5 digits') });
  }
  const json = asciiJson({ generatedFrom: 'src/engine/validate.ts, LAST4_RE and checkLastDigitsInput in src/shared/state.ts', cases: out });
  expect(json).toMatch(/^[\x20-\x7e\n]*$/);
  writeFileSync('ios/Packages/BestCardEngine/Tests/BestCardEngineTests/Resources/ts_last_digits.json', json + '\n');
});
