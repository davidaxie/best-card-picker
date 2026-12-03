# Schema changes

Append only. Newest at the bottom. Each entry says who asked, what changed, and whether golden tests changed.
The PRD schema is the contract; everything here is an addition to it. Both engines must follow `docs/ENGINE_SPEC.md`.

## 2026-11-18 (extension session): additions made while writing M0

All additions are optional fields. A file written to the PRD's original example schema still loads.

**cards.json, card object**
- `shortCode` (string): toolbar badge text (GOLD, CSP, FU, BCE, UA, AA).
- `color` (string, `#RRGGBB`): badge and pill color.
- `preferredFor` (array of `{ category, reason }`): the PRD's perk preference, expressed as data instead of code. United Explorer on `airline_united`, AA card on `airline_aa`, and Sapphire Preferred on `chase_travel` (PRD says CSP wins there for the $100 hotel credit; CSP and FU both earn 5x, so the perk entry makes that explicit instead of relying on file order).
- `enabled` (boolean, default true): card editor can switch a card off without deleting it.
- `last4` (string of exactly 4 digits): optional, per PRD privacy rule 1. Nothing else about the card number is allowed.
- `verify` (array of field names, e.g. `["foreignFeePct"]`): card-level "verify" flags from the PRD seed table.
- `note` (string).

**cards.json, rule object**
- `usOnly` (boolean): rule is dropped on foreign purchases (PRD scoring step 3). Set on all three Blue Cash Everyday rules and on Amex Gold `us_supermarket` (the issuer bonus is for US supermarkets).
- `verify` (boolean): the PRD's "verify" marks. Set on Amex Gold `airline_direct` (from the PRD) and Amex Gold `amex_travel_prepaid_hotel` (added: some issuer pages show a lower rate).
- `note` (string).

**cards.json and merchants.json, merchant object**
- `name` (string): display name.
- `onlineNetworks` (array of networks): hard acceptance list for online purchases, alongside the PRD's `inStoreNetworks`.
- `mayNotTakeAmex` (boolean): soft flag, only adds a warning.
- `verify` (boolean), `note` (string).
- `match` semantics: a value containing a dot is a domain, anything else is a brand matched against place names. See `docs/ENGINE_SPEC.md`.

**New files**
- `data/merchants.json`: `{ version, updated, merchants: [merchant] }`, same merchant object as cards.json. Entries in cards.json `merchants` win over merchants.json.
- `data/categories.json`: `{ version, categories: [{ id, label, phrase }] }`, display labels for the 18 canonical categories, so both apps show the same words.
- `data/golden_tests.json`: format documented in `docs/ENGINE_SPEC.md`.
- `data/cards.schema.json`, `data/merchants.schema.json`: JSON Schema (draft 2020-12) for the two data files.

**Engine output additions** (beyond the PRD's `{ cardId, rate, centsPerDollar, reason, runnerUp, warnings }`)
- `basis`: `bonus`, `base` or `perk`.
- `category`: the category actually used.
- `warnings` are `{ code, message }`. Golden tests compare the codes only.

Golden tests: written against these additions from the start (47 cases).

## 2026-11-19: last four digits move out of cardsFile (extension storage only)

- The schema is unchanged: `card.last4` is still allowed in a cards file, so an exported file with digits still validates and the iPhone app can still read it.
- The Chrome extension no longer stores digits inside `cardsFile`. They live in a separate `chrome.storage.local` key, `last4: { [cardId]: "1234" }`. On load, any `card.last4` found in stored `cardsFile` is moved there once.
- Export omits `last4` unless the user ticks "Include last four digits". Import moves any `last4` into the separate key.
- `data/cards.json` never carries `last4`; a unit test checks this.

## 2026-11-19: `last4` accepts 4 or 5 digits

- `card.last4` pattern loosened from `^[0-9]{4}$` to `^[0-9]{4,5}$` in `data/cards.schema.json` and `src/engine/validate.ts`. Amex shows a 5-digit ending on its own site. The field keeps its name for compatibility.
- Matching on a checkout page: stored and shown digits match when the shorter is the end of the longer. A stored `12345` matches a page showing `2345`; a page showing all 5 must agree on all 5.
- iPhone: `ios/Packages/BestCardEngine/Sources/BestCardEngine/Validator.swift` still requires exactly 4, so an exported cards file with a 5-digit value fails there until it is loosened the same way.

## 2026-11-19: Auto mode removed from the extension (click-only)

- Extension storage: `settings.autoMode` and `neverSites` are gone. They are deleted on install, update and browser start, along with the old registered all-sites content script and any `<all_urls>` grant.
- No change to `data/*.json` or the engine.

## 2026-12-03: abroad, fee cards rank after no-fee cards (engine rule, both engines)

- Who asked: the PRD acceptance check "A site priced in GBP shows the foreign fee warning and never recommends Freedom Unlimited or Blue Cash Everyday", which the old ranking broke for drugstores (FU nets 3x UR = 6.0 minus its 3% fee = 3.0 cents and beat the no-fee cards at 2.0, while the warning told the user to avoid FU).
- Engine: new ranking step 0 in `docs/ENGINE_SPEC.md`. When the purchase is foreign, cards with `foreignFeePct > 0` sort after every no-fee card. The fee is still subtracted from `centsPerDollar`, and a fee card is still the pick when only fee cards are accepted. When that happens, the `foreign_fees` warning names the pick instead of telling the user to avoid it.
- No change to `data/cards.json`, `data/merchants.json` or any schema.
- Golden tests: 2 new cases (`foreign-drugstore`, `foreign-drugstore-only-fee-cards`), 49 in all. No existing case changed. `ts_parity.json` regenerated.

## 2026-12-03: iPhone checks card endings byte by byte

- Correction to the 2026-11-19 entry above: the iPhone validator was loosened to 4 or 5 digits in commit 18254c0, so plain 4- and 5-digit endings already agreed on both sides.
- The iPhone check compared Swift Characters against "0"..."9", which let a digit carrying a combining mark or variation selector through (for example `1234` followed by U+FE0F counts as 4 Characters, each sorting between "0" and "9"). The extension's `/^\d{4,5}$/` rejects those. `CardsValidator.isValidLastDigits` now checks ASCII bytes, and the card editor keeps only ASCII digits (`CardsValidator.cleanLastDigits`).
- Cross-check: `ios/scripts/parity/last-digits.test.ts` dumps the extension's verdict on 17 tricky inputs to `ts_last_digits.json`; the Swift tests must give the same answer for each.
- No schema change; no golden test change.

## 2026-12-03: card editors refuse a long or odd last-digits entry instead of trimming it

- Who asked: review of #1–#3. This was already wrong before #2.
- Before, pasting `0000 1111 2222 3333` into the last-digits field stored `00001`. Both editors did this: the iPhone kept the first 5 ASCII digits, and the extension's `maxlength=5` cut the paste. `Visa ending in 1234 exp 12/27` became `12341`. The iPhone also dropped other scripts' digits (Arabic-Indic, full-width) without a word, so Save stored no ending.
- Now both editors check the field at Save with the same rule: `checkLastDigitsInput` in `src/shared/state.ts` and `CardsValidator.checkLastDigitsInput` in Swift. Spaces, tabs and line breaks at either end are ignored. Blank means no ending. Exactly 4 or 5 ASCII digits are stored. Anything else stores nothing and Save shows `That's more than 5 digits. Enter only the last 4 or 5 digits, never the full card number.` (more than 5 digits) or `Last digits must be 4 or 5 digits (0-9), or empty.`
- `CardsValidator.cleanLastDigits` is removed. The extension's field has no `maxlength` now.
- `ts_last_digits.json` now also holds the editor's answer for each input, and the Swift tests must match it word for word. The inputs grew from 17 to 28. Invisible characters are written as `\u` escapes in `last-digits.test.ts` and in the JSON, which is now pure ASCII.
- No schema change: stored values are still 4 or 5 digits.
