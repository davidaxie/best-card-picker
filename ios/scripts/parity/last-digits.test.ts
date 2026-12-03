// Dumps the extension's verdict on card endings (the `last4` field) so the
// Swift validator can be checked against it input by input. Both the engine
// validator and the extension's storage check must agree here first.
// Run: ios/scripts/ts-parity.sh. Every input is made up; never real digits.
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cards from '../../../data/cards.json';
import { validateCardsFile } from '../../../src/engine';
import { LAST4_RE } from '../../../src/shared/state';

const INPUTS = [
  '1234',
  '12345',
  '0000',
  '00000',
  '123',
  '123456',
  '',
  '12a45',
  '12 45',
  ' 1234',
  '1234\n',
  '٣٤٥٦', // Arabic-Indic digits
  '１２３４', // full-width digits
  '1234́', // combining acute accent on the last digit
  '1234️', // emoji variation selector
  '1⃣234', // combining keycap
  '12​34', // zero-width space
];

test('dump extension verdicts on card endings', () => {
  const out = INPUTS.map((input) => {
    const file = structuredClone(cards) as unknown as { cards: Record<string, unknown>[] };
    file.cards[0]!.last4 = input;
    const valid = validateCardsFile(file).ok;
    expect(LAST4_RE.test(input), JSON.stringify(input)).toBe(valid);
    return { input, valid };
  });
  expect(out.filter((c) => c.valid).map((c) => c.input)).toEqual(['1234', '12345', '0000', '00000']);
  writeFileSync(
    'ios/Packages/BestCardEngine/Tests/BestCardEngineTests/Resources/ts_last_digits.json',
    JSON.stringify({ generatedFrom: 'src/engine/validate.ts and src/shared/state.ts LAST4_RE', cases: out }, null, 2) + '\n',
  );
});
