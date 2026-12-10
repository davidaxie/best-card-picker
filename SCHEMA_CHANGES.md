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

## 2026-12-03: verify flags cleared after checking issuer pages

- Who asked: the open "verify" items in the hand-over (Gold 3x airline_direct, Gold 5x prepaid hotels on AmexTravel, Citi AA 0% foreign fee, costco.com card acceptance).
- Sources, all read on 2026-12-03:
  - Amex Gold: https://www.americanexpress.com/us/credit-cards/card/gold-card/ lists 3X on flights booked directly with airlines or on AmexTravel.com, and 5X on prepaid hotels booked on AmexTravel.com or the Amex Travel App. `verify` removed from both rules; notes cite the page.
  - Citi AAdvantage Platinum Select: https://www.citi.com/credit-cards/citi-aadvantage-platinum-elite-credit-card says no foreign transaction fees. Card-level `verify: ["foreignFeePct"]` removed. The page did not mention the 2027-01-24 fee and earning change, so that note stays.
  - costco.com: https://customerservice.costco.com/app/answers/answer_view/a_id/719 lists Visa, Mastercard, the Costco Anywhere Visa, PIN debit, Costco Shop Cards and Affirm; no Amex and no Discover. `onlineNetworks` is now `["visa", "mastercard"]` and `verify` is removed. None of the six cards is Discover, so no pick changes.
- `data/merchants.json` keeps `verify` on amextravel.com: only prepaid hotels earn 5X there.
- Not checked: Blue Cash Everyday (the issuer page did not load for the fetcher).
- No schema or engine change. `data/cards.json` `updated` is now 2026-12-03.
- Golden tests: same picks, rates and cents. Warnings changed in 5 cases: `map-delta-airline-direct` and `fallback-airline-direct` lose `verify_rule`; `map-amextravel` keeps only `verify_merchant`; `map-costco-online` has none; `foreign-aa-verify-fee` is renamed `foreign-aa-no-fee` and keeps only `foreign_fees`. `ts_parity.json` regenerated.
- The `verify_rule` and `verify_card` warnings no longer fire on bundled data, so `tests/engine.test.ts` and `EngineTests.swift` flag a copy of the cards and check both messages word for word.

## 2026-12-03: fee warning wording, blank numbers in the card editors

- Who asked: review of #1–#3.
- Engine, both sides: when every no-fee card is turned off or not accepted abroad, `foreign_fees` now reads `Foreign purchase: none of your no-fee cards can be used here, so <Name> adds its <fee>% fee.` It used to say "are accepted here", which was wrong when the user had turned those cards off. The warning code and the pick are unchanged. `ts_parity.json` regenerated.
- Card editors (extension options page and iPhone): a blank base rate or foreign fee is refused at Save with `<Name>: enter a base rate.` or `<Name>: enter a foreign fee, 0 if none.` Before, it saved as 0, and abroad a cleared fee ranked a fee card with the no-fee cards. Imports already refused a missing fee.
- `docs/ENGINE_SPEC.md` Ranking step 0 now records David's decision (2026-12-03, "prioritize no fee"): abroad a fee card always ranks after every no-fee card, even when it would earn more after the fee, and this comes before the perk preference. Behaviour is unchanged.
- No schema change. New golden case `foreign-fee-card-earns-more`: Chase Travel abroad with Sapphire Preferred and Gold off picks the AA card at 1.45, though Freedom Unlimited nets 7.0 after its fee. The bundled data can't show fee-before-perk because no perk card has a fee, so unit tests in both engines pin it.

## 2026-12-03: card editors refuse a long or odd last-digits entry instead of trimming it

- Who asked: review of #1–#3. This was already wrong before #2.
- Before, pasting `0000 1111 2222 3333` into the last-digits field stored `00001`. Both editors did this: the iPhone kept the first 5 ASCII digits, and the extension's `maxlength=5` cut the paste. `Visa ending in 1234 exp 12/27` became `12341`. The iPhone also dropped other scripts' digits (Arabic-Indic, full-width) without a word, so Save stored no ending.
- Now both editors check the field at Save with the same rule: `checkLastDigitsInput` in `src/shared/state.ts` and `CardsValidator.checkLastDigitsInput` in Swift. Spaces, tabs and line breaks at either end are ignored. Blank means no ending. Exactly 4 or 5 ASCII digits are stored. Anything else stores nothing and Save shows `That's more than 5 digits. Enter only the last 4 or 5 digits, never the full card number.` (more than 5 digits) or `Last digits must be 4 or 5 digits (0-9), or empty.`
- `CardsValidator.cleanLastDigits` is removed. The extension's field has no `maxlength` now.
- `ts_last_digits.json` now also holds the editor's answer for each input, and the Swift tests must match it word for word. The inputs grew from 17 to 28. Invisible characters are written as `\u` escapes in `last-digits.test.ts` and in the JSON, which is now pure ASCII.
- No schema change: stored values are still 4 or 5 digits.

## 2026-12-03: Blue Cash Everyday checked against its Card Member Agreement

- Who asked: the Blue Cash Everyday item left open on 2026-12-03 (its card page did not load for the fetcher).
- Source: Amex's Blue Cash Everyday Card Member Agreement, "As of: 09/30/2026", https://www.americanexpress.com/content/dam/amex/en-us/company/legal/cardmember-agreements/public-site-2026-q3-pdf-cmas/cps-lending/blue-cash-everyday-09-30-2026.pdf, read 2026-12-03. The card's terms page (https://americanexpress.com/us/credit-cards/card-application/apply/supplementary/terms/blue-cash-everyday-credit-card/36182-9-0) gives the same three 3% categories.
- Confirmed, no data change: 3% on the first $6,000 a calendar year at U.S. supermarkets, on U.S. online retail, and on gasoline at U.S. gas stations, each with its own $6,000; then 1%; 1% on everything else; foreign transaction fee 2.7%; no annual fee; reward dollars redeem as a $1 statement credit each (so `cash` at 1.0 cent is right).
- Added notes only (card and its three rules) with the agreement's exclusions. The engine ignores notes, so no pick, golden case or parity dump changes.
- Found: the gas category is gasoline at U.S. gas stations. EV charging, and gas sold at superstores, supermarkets or warehouse clubs (Costco gas), earn 1%. The app's `gas_ev` joins gas and EV charging, so it overstates this card at EV chargers and warehouse-club pumps. No pick changes today: Sapphire Preferred's 3x (6.0 cents) wins `gas_ev`. With Sapphire Preferred turned off, `gas_ev` picks Blue Cash Everyday (3.0 cents, tied with Freedom Unlimited and broken toward cash), which is wrong at an EV charger (1.0 cent there). Open question for David in `PRD.md`: keep one category with this note, or split `gas_ev`.

## 2026-12-10: card catalog, category tree, dated rules and cap periods (both engines)

- Who asked: David approved the card catalog PRD (`card-catalog-PRD.md`, answers Q1–Q14 all as recommended) on 2026-12-10, including the step B engine work in the same release and splitting `gas_ev`.
- All additions are optional fields. A cards file written before this change still loads and scores the same, except that rules on `airline_direct` now also cover the new airline brands (see Categories).

**Categories** (`data/categories.json`, 18 → 34)
- New optional fields: `parent` (rules on the parent apply when a card has none on the category), `hidden` (not offered in the category pickers; still a rule and merchant category) and `proper` (keeps its capitals mid-sentence).
- `gas_ev` stays as a hidden umbrella over the new `gas` and `ev_charging`; `costco_gas` sits under `gas`. A rule on `gas_ev` still covers both, so stored cards keep working. Purchases and merchants must use a child: the validators refuse a merchant on `gas_ev`, and the iPhone and extension now send `gas` for gas stations and `ev_charging` for chargers.
- Brand categories, hidden, each under its generic parent: `airline_delta`, `airline_southwest`, `airline_alaska`, `airline_jetblue` (`airline_united` and `airline_aa` now have `airline_direct` as their parent in data instead of in code), `hotel_marriott`, `hotel_hilton`, `hotel_hyatt`, `hotel_ihg` (under `hotel_direct`), `whole_foods` (under `us_supermarket`), `amazon` (under `us_online_retail`), `costco` (under `wholesale_club`), `apple` (under `general`). New visible category `aa_hotels_cars`.

**cards.json, rule object**
- `from`, `until` (`YYYY-MM-DD`, inclusive): the rule applies only on those dates. With no purchase date it never applies. `PurchaseContext.date` is the new input; both apps pass the device's local date.
- `capPeriod` (`year` | `quarter` | `month`, default `year`): `capUsdPerYear` is the cap for one period.
- `capGroup`: rules with the same group share one cap; they must agree on amount and period.

**cards.json, card object**
- `catalogId`, `catalogRevision` (from 1), `catalogEdited`, `catalogChoices` (`{ optionId: [choiceId] }`, plus `quarters` for activated rotating quarters).
- `cards` may be empty: a fresh install starts with no cards, and the last card can be removed.

**Engine**
- Rule selection walks the category chain (category, parent, grandparent) and drops inactive dated rules before it; the hard-coded `airline_united`/`airline_aa` → `airline_direct` fallback is gone (it is data now). See `docs/ENGINE_SPEC.md`.
- `cap_near_limit` names the period: "near its $1500 quarterly cap".
- Cash-back currencies are `cash` and any id ending in `_cash` (`bofa_cash`), for "%" versus "x".
- Cap state keys: a capped rule in a `capGroup` reads `capState[cardId]["group:<capGroup>"]`, one entry for the whole group; an ungrouped capped rule still reads `capState[cardId][category]`. Before this change no rule had a `capGroup`, so every stored cap switch keeps working. Two rotating quarters that both pay at, say, US supermarkets have their own groups, so marking one quarter's cap reached leaves the other alone.
- Validator messages mask anything card-shaped (`[card number removed]`), so a pasted number is never shown or logged. The TypeScript validator also checks object keys for card numbers.
- Card-shaped now means the same in both apps: 12 or more digits with only spaces and dashes between them, however many (the extension used to need 13 digits and allowed one separator between digits; the iPhone already used this rule).

**New files**
- `data/catalog.json` (56 personal cards; Aviator Red accounts became the Citi AAdvantage Platinum Select in April 2026, so it is a search alias of that entry, not a card) and `data/catalog.schema.json`. `src/engine/catalog.ts` and `src/engine/caps.ts`, with Swift ports `Catalog.swift` and `Caps.swift`.
- `data/catalog_tests.json`: 208 hand-checked earn rates covering all 56 cards, run by both engines.
- `ios/scripts/parity/catalog.test.ts` writes `ts_catalog.json`, replayed by `CatalogParityTests.swift`.

**Data changes**
- `data/merchants.json`: brand domains and names move to their brand categories (amazon.com → `amazon`, delta.com → `airline_delta`, marriott.com → `hotel_marriott`, Whole Foods → `whole_foods`, apple.com → `apple`, and so on); gas brands → `gas`; ChargePoint, Electrify America, EVgo and Tesla Supercharger → `ev_charging`. Added aadvantagehotels.com and aadvantagecars.com (`aa_hotels_cars`).
- `brands.json` (iPhone place names, rebuilt by `ios/scripts/build-brands.py`): `gas_ev` split into 193 `gas` and 26 `ev_charging` brands; 86 hotel sub-brands moved to the four hotel brand categories; Apple Store → `apple`.
- `data/cards.json` (David's six cards): the AA card's 2027-01-24 terms are dated rules (2x EV charging, streaming and Rides and Rails, 3x AAdvantage Hotels and Cars) and its gas rule is `gas`; Blue Cash Everyday's gas rule is `gas` (its issuer terms exclude EV charging); the Costco merchants use `costco` and `costco_gas`. All six cards still link to the catalog silently.

**Golden tests**: 50 → 71 cases. 21 new (dated AA rules on the day before, first day, with no date and with a bad date; brand fallback for Delta, Hilton, Costco and Whole Foods; Costco gas and its shared cap; rotating quarters on their first and last days; a quarterly cap that leaves an uncapped rule; `bofa_cash` as cash). 13 existing cases changed only their expected `category` (and two their input, `gas_ev` → `gas`): the merchant now resolves to a brand or child category; every pick, rate and cent value is the same. `ts_parity.json` and `ts_random_parity.json` regenerated.

## 2026-12-10 (catalog session): My cards in both apps (catalog PRD M2, M3, M5)

No change to `cards.json`, `catalog.json` or the engine. Stored app state gains one key, and the default changes.

**Stored state (`chrome.storage.local` and the iPhone's `AppData`)**
- `pendingReview` (array of card ids, optional): cards linked to the catalog whose stored rules differ from it. The card shows Review until the user picks Use catalog rules or Keep mine. Absent in older data, which loads as empty.
- A fresh install stores an empty card file (`cards: []`, `pointValuesCents: { cash: 1 }`) at once, and so does clearing everything; an update can then tell it from a build that never saved its cards. An existing install keeps its cards. An extension updated from a version that never saved its cards keeps the six it was using, linked to the catalog.
- On load, both apps link cards to the catalog (`catalogId`, `catalogRevision`, plus `catalogEdited` and a `pendingReview` entry when the rules differ), move per-site and per-place `gas_ev` choices to `gas`, move `card.last4` into the separate last-digits store, and clear cap switches from an earlier quarter or month. Running it twice changes nothing.
- Last digits may be 4 or 5 digits (Amex prints 5). Anything longer is refused, never cut down.
- Cap switches stay when a card's rules are replaced (Update card, Reset to catalog rules, Use catalog rules, an editor save): a switch moves to the new rule that covers the same category, its parent or a child (a cap marked reached on `gas_ev` becomes the one on `gas`), and one no rule uses any more is dropped. The cap lists show only switches whose rules apply today, so an ended quarter's switch goes away.
- Turning a rotating quarter off takes off every rule dated exactly to that quarter, even one a later catalog revision or the user changed.
- iPhone shared snapshot (App Group, read by the widget): `lastAnswer.cardId` (string, optional). The widget shows the last answer only while that card is still in My cards and turned on, under its current nickname. A snapshot written before this has no `cardId`, so its answer is not shown until the next one.
- iPhone dates (`Today.string`) are Gregorian whatever calendar the phone uses, like the extension's.
- With cards saved but all turned off, both apps say "All your cards are turned off. Turn one on to get answers." and offer My cards instead of the catalog. With no cards they still say "Add your cards to get answers."
- Both apps refuse a card-shaped run (12 or more digits) in the nickname typed in "Just got this card?". The iPhone card editor also refuses one in any text on the card (nickname, badge, note, perk reason, rule note), as the extension already did.

**New files**
- `scripts/catalog-report.mjs` and `data/CATALOG_CHANGES.md` (PRD 9.5); see the README's catalog refresh checklist. Its revision check compares earn fields only (rule rates, caps, dates, network, currency, fees, perk categories, answers, and the quarters both versions have): notes, verify flags, perk reasons, labels and adding or dropping a quarter need no bump. Its verify and dated-rule lists include rules inside quarters and answers.
- `ios/scripts/parity/app.test.ts` writes `ts_app.json`: every catalog entry's facts, fee, status, source line, unconfirmed fields, card face and alias matches, plus cap switch, currency, pick and rounding text. `AppParityTests.swift` checks the iPhone shows the same words and colours.

## 2026-12-10 (catalog session): review fixes before merge (both apps)

Who asked: the coordinator's review of `feature/card-catalog` at 0dbf350.

**Data files**
- The merchant entries the bundled `data/cards.json` carried move to `data/merchants.json`: `costco` and `costco.com` (category `costco`), `costco gasoline` (`costco_gas`), `united.com` (`airline_united`), with the same networks and note. `data/cards.json` now holds David's six cards and no `merchants` list, so a fresh install (whose card file never had one) knows Costco: Visa only in store, Visa and Mastercard on costco.com.
- No schema change: a card file may still carry its own `merchants`, and those still win over merchants.json.

**Migration (both apps, on load and on import)**
- A stored or imported card file drops the four entries every build before the catalog stored, matched by `match` and old category: (`costco`, `wholesale_club`), (`costco gasoline`, `gas_ev`), (`costco.com`, `wholesale_club`), (`united.com`, `airline_united`). Any other merchant entry on `gas_ev` moves to `gas`. A list this empties is removed. TypeScript `migrateMerchants` in `src/engine/merchant.ts`, Swift `CardsFile.migratingMerchants()`. Without this, an update kept `gas_ev` on a merchant (every editor Save then failed validation), and the old entries outranked merchants.json, so Costco Anywhere's `costco` and `costco_gas` rules never applied.
- Remembered categories (extension per-site, iPhone per-place and saved places) come up to date. Saved places kept the category the merchant lists gave them when saved (on main a saved Costco was `wholesale_club`, Costco Gasoline `gas_ev`), and an explicit category beats the merchant's. So where the merchant lists (and on iPhone, the brand list) now know the site or place under a category inside the stored one, that one is used: Costco becomes `costco`, Costco Gasoline `costco_gas`, a charger on `gas_ev` `ev_charging`, Whole Foods on `us_supermarket` `whole_foods`. Rules on the stored category still apply through the parent chain. Otherwise the stored category stays, except `gas_ev`, which becomes `gas`.

**Behaviour**
- iPhone answers (arrival alert, Siri, Shortcuts, Here, the tiles) leave out a quarterly or monthly cap switch from an earlier period even before the app comes to the front to clear it: `AppData.options(today:)` rolls them. The stored switch clears at the next roll, as before.
- Card editors (both apps): Save drops the cap period and group of a rule whose cap is blank. The editors keep them while the amount is cleared to be retyped, so a quarterly cap stays quarterly. Before, the extension kept a catalog rule's explicit `"capPeriod": "year"` and Save failed; the iPhone dropped them on every keystroke.
- Extension card editor: turning a card off or on from its row while its editor is open is kept at Save, unless "Use this card" was changed in the editor too.
- Extension import keeps Review flags and cap switches for card ids still in the file, as the iPhone does, plus Review for newly linked cards that differ. Saved last digits for those ids stay too (the iPhone keeps digits inside each card, so its import takes them from the file).
- The card-number check (both apps) leaves out real YYYY-MM-DD dates that touch no other digit, so "2026-10-01 - 2026-12-31" in a note is allowed. Twelve or more remaining digits with only spaces and dashes between them are still refused. TypeScript `looksLikeCardNumber` replaces `CARD_NUMBER_RE`; Swift `containsCardNumber` and `redactCardNumbers` follow the same steps.

**Tests**
- Golden tests: same 71 cases and results (the golden runs already load merchants.json); one description fixed.
- New fixture `tests/fixtures/cards-main.json` (main's bundled card file), copied for the Swift tests by `ios/scripts/sync-shared-data.sh`. Migration and import tests start from it in both apps.
- `ts_last_digits.json` gains a `cardNumbers` list (looksLikeCardNumber and redactCardNumbers on date ranges and made-up card-shaped runs) that the Swift tests check word for word.
