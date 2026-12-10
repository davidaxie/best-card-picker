// Dumps the extension's verdicts on card endings (the `last4` field) so the
// Swift side can be checked against it input by input:
// - `valid`: the stored-value check (engine validator and LAST4_RE agree first).
// - `editor`: what the card editor does at Save (checkLastDigitsInput).
// And on text that may hold a card number (`cardNumbers`): whether
// looksLikeCardNumber flags it, and what redactCardNumbers leaves.
// Run: ios/scripts/ts-parity.sh. Every input is made up; never real digits.
// Invisible characters are written as \u escapes, here and in the JSON.
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cards from '../../../data/cards.json';
import { validateCardsFile } from '../../../src/engine';
import { looksLikeCardNumber, redactCardNumbers } from '../../../src/engine/validate';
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

/** Notes and nicknames: date ranges are dates; card-shaped runs (made up) are not. */
const CARD_NUMBER_INPUTS = [
  'Bonus from 2026-10-01 - 2026-12-31',
  '2026-10-01 - 2026-12-31',
  '2026-10-01-2026-12-31',
  '2026-10-01 2026-12-31 0000',
  '1900-01-01 2099-12-31',
  '2026-02-31 - 2026-04-31', // day checked 01-31 only, like the regex
  '1899-12-31 2100-01-01',
  '2026-13-01 - 2026-14-31',
  '2026-10-32 - 2026-12-32',
  '12026-10-01 - 12026-12-31',
  '2026-10-011 - 2026-12-311',
  '0000 1111 2222 3333',
  '0000-1111-2222-3333 2026-12-31',
  '2026-10-01 0000 1111 2222 3333',
  '0000 2026-10-01 1111 2222 3333',
  '1-800-432-1000',
  '٢٠٢٦-١٠-٠١ - ٢٠٢٦-١٢-٣١', // Arabic-Indic digits: not digits on either side
  '2026‑10‑01 ‑ 2026‑12‑31', // non-breaking hyphens: not dashes
  '',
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
  const cardNumbers = CARD_NUMBER_INPUTS.map((input) => ({ input, flagged: looksLikeCardNumber(input), redacted: redactCardNumbers(input) }));
  expect(cardNumbers.filter((c) => c.flagged).map((c) => c.input)).toEqual([
    '1899-12-31 2100-01-01',
    '2026-13-01 - 2026-14-31',
    '2026-10-32 - 2026-12-32',
    '12026-10-01 - 12026-12-31',
    '2026-10-011 - 2026-12-311',
    '0000 1111 2222 3333',
    '0000-1111-2222-3333 2026-12-31',
    '2026-10-01 0000 1111 2222 3333',
    '0000 2026-10-01 1111 2222 3333', // 12 digits after the date
  ]);
  const json = asciiJson({
    generatedFrom: 'src/engine/validate.ts (validateCardsFile, looksLikeCardNumber, redactCardNumbers), LAST4_RE and checkLastDigitsInput in src/shared/state.ts',
    cases: out,
    cardNumbers,
  });
  expect(json).toMatch(/^[\x20-\x7e\n]*$/);
  writeFileSync('ios/Packages/BestCardEngine/Tests/BestCardEngineTests/Resources/ts_last_digits.json', json + '\n');
});
