# Best Card Picker

Private, local-only tools that tell you which of your credit cards earns the most on a purchase.
You add your cards from a bundled catalog of 56 US personal cards (`data/catalog.json`), and one
scoring engine, written in TypeScript and Swift, picks the best one. It is used by a Chrome extension
(this folder) and a SwiftUI iPhone app (`ios/`, see `ios/README.md`). No accounts, no servers, no
analytics, no network requests from the extension.

The iPhone app is headed to the App Store as Best Card Picker (free, US only; decided 2026-12-11).
The Chrome extension stays unpublished. Help: [SUPPORT.md](SUPPORT.md). Privacy policy:
[PRIVACY.md](PRIVACY.md). Release checklist and store listing: [ios/APPSTORE.md](ios/APPSTORE.md).

See `PRD.md` for the product spec, `docs/ENGINE_SPEC.md` for the exact scoring rules both engines
follow, `SCHEMA_CHANGES.md` for fields added beyond the PRD, and `data/CATALOG_CHANGES.md` for what
changed in each catalog release.

## Layout

| Path | What |
|---|---|
| `data/catalog.json` | The card catalog: 56 cards with earn rates, caps, questions, rotating quarters, fees, perks, sources and drawn card colours. |
| `data/catalog_tests.json` | 208 hand-checked earn rates covering all 56 cards. Both engines must pass them. |
| `data/CATALOG_CHANGES.md` | Append-only log of catalog releases. |
| `data/cards.json` | Six example cards: the golden-test fixture. Not installed for new users. |
| `data/merchants.json` | Map of about 300 shopping sites and store brands to categories. |
| `data/golden_tests.json` | 71 purchase cases with expected answers. Both engines must pass them. |
| `data/categories.json` | Labels, parents and phrases for the 34 categories (20 shown in pickers). |
| `data/*.schema.json` | JSON Schema for the data files. |
| `scripts/catalog-report.mjs` | Catalog refresh report and release check (see below). |
| `data/public_suffix.dat` | Bundled Public Suffix List (MPL 2.0), used to turn `shop.example.co.uk` into `example.co.uk`. |
| `src/engine/` | Pure TypeScript engine and validator, no dependencies. |
| `src/background/service-worker.ts` | Runs the engine, caches one result per tab, sets the toolbar badge. |
| `src/content/` | Injected only after you click the toolbar icon: page hints and checkout signals (`detect.ts`), the saved-card finder (`saved-cards.ts`) and the outline overlay (`highlight.ts`). |
| `src/popup/`, `src/options/` | Toolbar popup and options page (plain DOM). |
| `tests/` | Vitest unit tests, fixtures, and the Playwright suite in `tests/e2e/`. |

## Commands

```bash
npm install
```

```bash
npm test
```

Runs every golden case plus validator, merchant matching, detection, privacy and decision tests (Vitest).

```bash
npm run build
```

Typechecks and builds the extension into `dist/`.

```bash
npm run test:e2e
```

Builds `dist/` and `dist-e2e/`, then loads the extension in headless Chromium and checks it against
the fixture checkout pages. The first run may need `npx playwright install chromium`.
`dist-e2e/` adds host access because a headless test cannot click the toolbar icon to get
`activeTab`. Never load `dist-e2e/` for real browsing.

## Install in Chrome

1. `npm run build`
2. Open `chrome://extensions` and turn on Developer mode.
3. Click Load unpacked and pick the `dist/` folder.
4. Pin the extension. Click it on any shopping site to see the best card.

The extension only runs when you click its icon. Nothing is registered on any site and nothing pops
up on its own. The first time, the popup shows "Check this page" (or "Point to my card on this page"
if you saved card digits): press it once to let the extension read the page you clicked it on. After
that, each click on the icon reads that one page and outlines your card right away.

## How it decides (extension)

1. Merchant: the tab's host, reduced to its registrable domain with the bundled suffix list.
2. Category: your saved choice for that site, then the merchant map, then page hints (schema.org
   types, `og:site_name`, title words), then it asks you once in the popup.
3. Page reading (only after your click): page hints, prices and language from the page, plus
   checkout signals (URL words, card fields by `autocomplete`, payment iframes, "Place order"
   buttons). It only checks that fields exist; it never reads what you type.
4. Foreign: a country domain (.co.uk, .de, .jp), prices in another currency, or a non-US page
   language. You can override it per site in the popup.
5. Engine: see `docs/ENGINE_SPEC.md`. Uses today's date (for dated rules and rotating quarters),
   your point values, cash winning ties (a setting) and your manual "cap reached" switches.

## My cards

A new install has no cards; the popup says "Add your cards to get answers." and links to options.

- **Add a card** opens the catalog: type a card, bank or nickname ("CSP", "Amex Plat"), use the
  arrow keys and Enter, or filter by no annual fee, no foreign fee, cash back, travel, airline or
  hotel. The preview shows the card's earn rates, what it would be your pick for, and where the rules
  came from. Cards with a choice (BofA Customized Cash's 3% category) ask before adding.
- Adding saves at once, with Undo. "Just got this card?" then asks, all optional, for a nickname,
  the last 4 or 5 digits, what a new rewards currency is worth to you, and whether it replaces a card.
- Each card has Details, Edit (its own Save and Cancel), Turn off, Remove (with Undo for 10 seconds)
  and order buttons. Editing an earn rate marks it "Edited by you"; Use catalog rules puts it back
  and keeps your nickname and digits.
- When a catalog release changes a card you hold, it shows **Update** with the list of changes;
  nothing changes until you choose Update card or Keep mine.
- Point values start at the issuer's cash value (1.0¢ a point for most bank points) and are yours to
  change. Can't find a card? Create a custom card.

## Pointing at your saved card

If you add a card's last 4 or 5 digits in options (Amex shows 5 on its own site), the extension looks for the site's saved-card list
("Visa ending in 1234", "•••• 1234", "x1234", "Amex ...1234") and draws an outline with a small
"Best card" tag around the matching row. If the best card is not saved on that site but the runner-up
is, it outlines the runner-up and says so. A stored 5-digit ending also matches a page that shows
only the last 4. It happens when you click the toolbar icon on the checkout page. The outline keeps
up with the page for a minute (checkouts often re-render) and then stops watching. If you open the
payment step later, click the icon again or press "Look for my card again".

The outline is an overlay in a closed Shadow DOM with `pointer-events: none`, outside the site's form.
It reads page text and `aria-label` only, never input values, and never clicks, selects, focuses or
changes anything: you make the final click. A row that names a different network (Discover •••• 1234
when your Amex ends in 1234) is not a match.

## Permissions and privacy

- Installed permissions: `storage` and `activeTab` only. `scripting` is optional and requested by the
  popup's first "Check this page" press (Chrome grants it without a prompt because it has no
  warning). There is no all-sites access and no registered content script; `activeTab` limits each
  run to the one tab you clicked on. Updating from a build with the old Auto mode removes its
  registered script, its all-sites permission and its stored settings.
- Extension pages run under `script-src 'self'; object-src 'self'; connect-src 'none'`. The code has
  no `fetch`, `XMLHttpRequest`, WebSocket or beacon calls. `npm test` builds the extension into a
  temp folder and checks the manifest, the CSP and every built file (`tests/privacy.test.ts`, no
  browser needed); `npm run test:e2e` also records any request from the service worker, popup or
  options page in a live Chromium.
- The full privacy policy, for both the extension and the iPhone app, is in [PRIVACY.md](PRIVACY.md).
- Storage is `chrome.storage.local` only, never `chrome.storage.sync`.
- Cards are a nickname and, optionally, the last 4 or 5 digits. The validator rejects anything that
  looks like a card number, CVV, expiry or address field.
- Last four digits live in their own `chrome.storage.local` key (`last4`), never in `cardsFile` and
  never in the bundled `data/cards.json`. Export leaves them out unless you tick "Include last four
  digits". Importing a file that has them moves them into that key.
- "Clear all data" in options wipes per-site choices, cap toggles, settings and the
  saved last four digits.
- Do not commit exported `cards.json` files or anything with your own history in it.

## Catalog refresh checklist

The apps make no network requests, so catalog updates ship in builds: a quarterly refresh around the
16th of March, June, September and December (Chase opens the next Freedom Flex quarter on the 15th),
plus a release whenever an issuer announces a change that affects picks.

1. `node scripts/catalog-report.mjs` lists cards by check date, unconfirmed (`verify`) fields, rotating
   cards missing next quarter, dated rules starting or ending within 45 days, closed and discontinued
   cards, and revision changes against the last commit.
2. Re-read each `open` card's issuer page or terms by hand (issuers block automated fetching and their
   terms forbid it). Update `source.checkedOn`; a re-check that finds nothing new changes nothing else.
3. Add the next quarter's rotating categories, remove dated rules and quarters that have ended, and
   mark cards `closed_to_new` or `discontinued` (with `replacedBy`); never delete an entry.
4. Any change to an entry's `card`, `options` or `quarters` bumps its `revision`, so holders get Update.
   Announced changes go in early as dated rules (`from`/`until`) so they need no prompt.
5. Update `data/catalog_tests.json` for changed rates, run `npm test`, `ios/scripts/ts-parity.sh` and
   `node scripts/catalog-report.mjs --check` (it fails on an unbumped change, a lowered revision or a
   removed entry).
6. Add an entry to `data/CATALOG_CHANGES.md`: what changed, sources and dates read, revisions bumped,
   and every field still not confirmed on an open card.
