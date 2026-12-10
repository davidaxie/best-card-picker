# Engine spec (TypeScript and Swift must match exactly)

Reference implementation: `src/engine/recommend.ts` and `src/engine/merchant.ts`; the catalog and cap switches are `src/engine/catalog.ts` and `src/engine/caps.ts` (see "Catalog" below).
Golden cases: `data/golden_tests.json`. If this spec and the TypeScript code disagree, the code plus the golden tests win; file a note in `SCHEMA_CHANGES.md`.

## Inputs

```
recommend(cardsFile, merchantsFile, context, options) -> Recommendation
```

`context` (PurchaseContext)

| field | type | meaning |
|---|---|---|
| category | Category? | Category to score. When absent: the resolved merchant's category, else `general`. |
| merchant | string? | A domain/host (`amazon.com`, `smile.amazon.com`, a full URL is fine) or a place name (`Trader Joe's`). |
| channel | `online` \| `in_store` | Picks which merchant acceptance list applies. Required. |
| foreign | bool? | Foreign purchase flag set by the app. |
| currency | string? | ISO 4217. Anything other than `USD` (case-insensitive) means foreign. |
| country | string? | ISO 3166 alpha-2. Anything other than `US` means foreign. |
| acceptedNetworks | [Network]? | Hard acceptance list. Overrides the merchant's list. |
| mayNotTakeAmex | bool? | Soft flag; ORed with the merchant's flag. Only adds a warning. |
| date | string? | The device's local date, `YYYY-MM-DD`. Dated rules apply only when it is given and in range. Both apps pass today's date. |

`options` (EngineOptions)

| field | default | meaning |
|---|---|---|
| preferCashOnTie | true | On equal cents, a `cash` currency card beats a points card. `false` flips it (points win). |
| pointValuesCents | {} | Merged over `cardsFile.pointValuesCents` key by key. |
| disabledCards | [] | Card ids to skip (same as `enabled: false` on the card). |
| capState | {} | `capState[cardId][ruleCategory] = { reached?: bool, usedUsd?: number, period?: string }`. Keyed by the rule's category, not the purchase's. `period` is for the front ends only (see "Cap switches"). |

## Merchant resolution

Lists are searched in this order: `cardsFile.merchants` (may be absent), then `merchantsFile.merchants`.

1. **Host extraction.** Trim, lowercase. If it contains `://`, keep what follows. Cut at the first `/`, `?` or `#`. Drop a trailing `:port` and a trailing `.`. If the result contains a `.` and no whitespace, it is a host; otherwise it is a place name.
2. **Host lookup.** Split on `.`. For i = 0 up to (labelCount - 2): suffix = labels[i...] joined by `.`. For each list in order, for each entry in order: an entry hits if its `match` contains a `.` and `match.lowercased() == suffix`. Return the first hit. No hit after the 2-label suffix: no merchant. (So `smile.amazon.com` -> `amazon.com`; `travelsecure.chase.com` hits its own entry before `chase.com`.)
3. **Name lookup.** `normalize(s)` = lowercase; delete `'` and U+2019; replace each maximal run of characters outside `[a-z0-9]` with one space; trim. Only entries whose `match` has no `.` are brands. A brand hits when `name == brand` or `name` starts with `brand + " "` (both normalized). The longest normalized brand wins; on equal length, the earlier list then the earlier entry wins. Empty normalized name: no merchant.

## Scoring

Let `category` = context.category ?? merchant?.category ?? `general`.
Let `foreign` = context.foreign == true OR (currency present and uppercased != `USD`) OR (country present and uppercased != `US`).
Let `accepted` = context.acceptedNetworks ?? (channel == in_store ? merchant?.inStoreNetworks : merchant?.onlineNetworks). Absent means every network.

**Candidates**: cards in file order where `enabled != false`, id not in `disabledCards`, and (`accepted` absent or contains `card.network`). Remember each card's file index.

**Categories** (`data/categories.json`, 34 of them): each has a `label`, a `phrase`, and optionally
- `parent`: rules on the parent apply when the card has none on this category. The chain is the category, its parent, the parent's parent and so on: `airline_united` -> `airline_direct`; `hotel_marriott` -> `hotel_direct`; `costco_gas` -> `gas` -> `gas_ev`; `ev_charging` -> `gas_ev`; `whole_foods` -> `us_supermarket`; `amazon` -> `us_online_retail`; `costco` -> `wholesale_club`.
- `hidden`: not offered in the category pickers (the iPhone grid, the extension popup). Merchants and brand lookups may still use it (`amazon`, `hotel_marriott`), and it is still a rule category.
- `proper`: the label is a name and keeps its capitals mid-sentence.

An **umbrella** is a hidden category with children (`gas_ev`). A rule on it covers every child; a purchase or merchant is always one of the children, so validators refuse a merchant on an umbrella.

**Rule selection** for each candidate:
1. `eligible` = card.rules minus rules where (`usOnly` and foreign), minus rules whose cap is reached, minus rules not active on `date`.
   - A cap is reached when `capState[card.id][rule.category].reached == true`, or when `usedUsd` and `capUsdPerYear` are both present and `usedUsd >= capUsdPerYear`. A rule without a cap never is.
   - A rule with neither `from` nor `until` is always active. A dated rule needs a valid `date` with `from <= date <= until` (both inclusive, either may be absent); with no date it is never active, so a missing date can't switch terms early.
2. Walk the category chain. At the first level that has an eligible rule, take the one with the highest rate (the first one on equal rate). No eligible rule at any level: no rule (base rate).

Ineligible rules are dropped before the walk, so when a capped `costco_gas` rule is reached, the card's `gas` or `gas_ev` rule applies if it has one, else the base rate. A rule in a `capGroup` shares its cap with the group (see "Cap switches"), so reaching it there turns off every rule in the group.

**Value**
- `rate` = rule ? max(rule.rate, card.baseRate) : card.baseRate
- `cents` = round4(rate * pointValues[card.currency] - (foreign ? card.foreignFeePct : 0)), with a missing point value treated as 0.
- `round4(x)` = sign(x) * roundHalfAwayFromZero(abs(x) * 10000) / 10000, and -0 becomes 0. In Swift: `(abs(x) * 10000).rounded(.toNearestOrAwayFromZero) / 10000` times the sign. JS uses `Math.round` on a non-negative number, which is the same thing.
- `basis` = `perk` if card.preferredFor has an entry for `category`; else `bonus` if a rule was selected and rule.rate > baseRate; else `base`.

**Ranking** (sort candidates; first is the pick, second is the runner-up):
0. If foreign: cards with `foreignFeePct == 0` before cards with a fee. (PRD acceptance: a site priced in another currency never recommends a fee card while a no-fee card is accepted. The fee is still subtracted from `cents`, and a fee card can still be the pick when only fee cards are candidates.) David decided on 2026-12-03 to prioritize no fee: abroad a fee card ranks after every no-fee card even when it would earn more after its fee (golden case `foreign-fee-card-earns-more`: Freedom Unlimited nets 7.0 on Chase Travel, but the AA card at 1.45 is the pick). This step also comes before the perk step, also his call: if the AA card had a fee, an aa.com fare in GBP would pick Amex Gold, not the AA perk. That part is pinned by the "fee tier before perk" tests in `tests/engine.test.ts` and `EngineTests.swift`; the bundled cards can't show it because no perk card has a fee.
1. `basis == perk` first.
2. Higher `cents` first (compare the rounded values exactly).
3. preferCashOnTie true: currency `cash` first. False: non-cash first.
4. Network rank: visa = mastercard = 0, discover = 1, amex = 2. Lower first.
5. Lower file index first.

## Output

```
{ cardId, rate, centsPerDollar, basis, category, foreign, reason, runnerUp: { cardId, centsPerDollar } | null, warnings: [{ code, message }], merchant, ranked }
```

With no candidates: cardId, rate, centsPerDollar, basis and runnerUp are null and the only warning is `no_accepted_card` (`foreign_fees` needs at least one candidate, so it cannot fire here).

Ranking step 0 settles the old foreign drugstore case (2026-12-03): Freedom Unlimited nets 3x UR (6.0) minus its 3% fee = 3.0 cents, more than the no-fee cards' 2.0, but it ranks after them abroad, so Sapphire Preferred is the pick (golden cases `foreign-drugstore` and `foreign-drugstore-only-fee-cards`).

**Warnings** (codes are compared in golden tests as a set; messages are free text):

| code | when |
|---|---|
| foreign_fees | foreign, and at least one candidate has foreignFeePct > 0. Message: `Foreign purchase: avoid <Name> (<fee>% fee), ...` listing every fee candidate; when the pick itself has a fee (every no-fee card is turned off or not accepted): `Foreign purchase: none of your no-fee cards can be used here, so <Name> adds its <fee>% fee.` |
| may_not_take_amex | (context.mayNotTakeAmex or merchant.mayNotTakeAmex) and the pick's network is amex |
| cap_near_limit | the pick's selected rule has capUsdPerYear, and usedUsd for it is >= 0.9 * cap and < cap. Message: `<Name> is near its $<cap> <yearly\|quarterly\|monthly> cap <phrase>.` |
| verify_rule | the pick's selected rule has `verify: true` |
| verify_card | foreign and the pick's card `verify` list contains `foreignFeePct` |
| verify_merchant | a merchant entry was resolved and it has `verify: true` |
| no_accepted_card | no candidates |

**Reason text** (not compared; suggested format):
- bonus: `4x at restaurants, about 8 cents per dollar`
- cash bonus: `3% cash back on US online retail, about 3 cents per dollar`
- base: `1.5x on everything else, about 3 cents per dollar`
- A currency is cash back (rates shown as `%`) when it is `cash` or ends in `_cash` (`bofa_cash`).
- perk: `Perk pick: free first checked bag and priority boarding on United (3x, about 3.6 cents per dollar)`
- foreign with a fee: append ` after the 3% foreign fee` to the value part.
Phrases come from `data/categories.json`.

## Cap switches (`src/engine/caps.ts`, Swift `Caps`)

- `capUsdPerYear` is the cap for one `capPeriod` (`year` when absent, `quarter` or `month`). Rules with the same `capGroup` share one cap and must agree on the amount and period.
- `capSwitches(card)`: one switch per `capGroup`, and one per ungrouped capped category, in the order the card lists them. A switch lists every rule category it covers.
- `setCapSwitch(capState, switch, { reached?, usedUsd? }, date)`: writes the same entry to every category of the switch, stamped with `period` = `2026-Q4` for quarterly caps or `2026-12` for monthly ones (none for yearly). `usedUsd: null` clears the amount.
- `rollCapPeriods(capState, cards, date)`: on launch, clears quarterly and monthly entries whose `period` is not the current one (or is missing). Yearly entries stay: card years differ by person. Returns the same object when nothing changed.
- `capSwitchOn`: the engine's own test (reached, or usedUsd >= cap) on the switch's first category.

## Catalog (`src/engine/catalog.ts`, Swift `Catalog` and `CatalogValidator`)

`data/catalog.json` (schema: `data/catalog.schema.json`) lists the cards users can add. An entry holds a card without id plus catalog fields: `revision`, `status`, `kind`, `issuer`, `aliases`, `annualFeeUsd`, `feeChange`, `perks`, `unscored`, `source`, drawn-face `art`, `options` (questions asked at Add), `quarters` (rotating categories the user activates), and `replacedBy`/`replaces` for renames.

- `instantiate(entry, answers)`: the card's rules in a fixed order: the entry's rules, then each option's chosen choices in catalog order (`set` overrides network, base rate or currency; `addRules`, `addPreferredFor`), then activated quarters in catalog order, their rules dated `from`..`until` of the quarter. Saved answers that no longer fit an option fall back to its default (`resolveChoices` reports them). The card gets `catalogId`, `catalogRevision` and `catalogChoices`.
- Add puts the card at the end with id `catalogId`, then `-2`, `-3` (trimmed to 41 characters). A missing point value comes from the catalog currency's `defaultCents`; an existing one is never overwritten.
- `earnFieldsEqual` compares network, currency, foreign fee, base rate, rules (category, rate, cap, period, group, usOnly, from, until, in any order) and `preferredFor` categories. Notes, verify flags and perk reasons don't count. An editor save that changes these marks the card `catalogEdited`.
- Update and Reset rebuild the card from the current revision with its saved answers and keep id, name, badge, colour, last digits and on/off. Keep mine sets `catalogRevision` to the entry's and `catalogEdited`.
- First launch with the catalog (`linkCatalog`): a card without `catalogId` whose id is a catalog id, or listed in an entry's `replaces`, is linked. It links silently when its earn fields equal the default answers; otherwise it is marked edited and the app offers Review.
- The text helpers (`earnLines`, `earnSummary`, `changeLines`, `unscoredLines`, `dateText`, `usdText`, `capText`, `datesText`) and search (`searchCatalog`: every query word must start a word of the name, issuer, issuer aliases or aliases, accents ignored; an empty query leaves out discontinued cards) give the same words in both apps.
- An entry is stale (the app says "may be out of date") when `source.checkedOn` is more than 120 days before today.
- Parity: `ios/scripts/parity/catalog.test.ts` dumps every function's output for every entry and answer combination, plus search, add, link, update, quarters, saved answers, cap switches and invalid catalogs, to `ts_catalog.json`; `CatalogParityTests.swift` replays it. `data/catalog_tests.json` holds rates checked by hand against the issuer terms; both engines run it.

## Golden test file

```
{ version, updated, description, cases: [ { id, description, input: PurchaseContext, options?: EngineOptions, extraCards?: [card], expected: { cardId, rate, centsPerDollar, basis, category, runnerUp, warnings: [code] } } ] }
```

Run every case against the bundled `data/cards.json` and `data/merchants.json`, with the case's `extraCards` appended after the bundled cards. Compare `cardId`, `rate`, `basis`, `category` exactly, `centsPerDollar` and `runnerUp.centsPerDollar` within 1e-9, and warnings as a set of codes.
