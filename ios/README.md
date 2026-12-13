# Best Card Picker: iPhone app

SwiftUI, iOS 17 or later, Swift 6, no third-party packages. It uses the same
card catalog (`data/catalog.json`), `cards.json` schema and scoring rules as
the Chrome extension, ported to Swift, so both always give the same answer.
See `../PRD.md`, `../docs/ENGINE_SPEC.md` and the catalog PRD.

## Layout

| Path | What |
|---|---|
| `Packages/BestCardEngine` | Local Swift package. `BestCardEngine` is the scoring engine, a port of `src/engine`. `CardPickerCore` holds storage, saved places, the MapKit category mapping and the answer text shared by every screen. |
| `App/` | The app: Pick tab (grid and store search), Map tab (nearby pins and saved places), Cards tab (My cards, the catalog, card details and editor), Settings, App Intents, CLMonitor alerts. |
| `Widget/` | Lock Screen and small Home Screen widget, plus a Control Center control on iOS 18 and later. |
| `Shared/` | Code built into both the app and the widget: App Group names and the Control Center intent. |
| `AppTests/`, `UITests/` | XCTest unit tests and UI tests for the app. |
| `scripts/sync-shared-data.sh` | Copies `../data/{cards,merchants,categories,catalog,golden_tests,catalog_tests}.json` into the package, and `../tests/fixtures/cards-main.json` (the card file builds before the catalog stored) into the `CardPickerCore` tests. It also runs as an Xcode build phase. It never edits `data/`. |
| `scripts/build-brands.py` | Builds the bundled store list `CardPickerCore/Resources/brands.json` (about 3,900 US chains) from the name-suggestion-index. Rerun it to refresh the list; see the header of the script. |
| `scripts/preflight.sh` | TestFlight pre-flight check, read-only, needs no Xcode: plists parse, build numbers follow `project.yml`, privacy manifests, bundle IDs and App Group, iPhone only, no team ID committed. See [TESTFLIGHT.md](TESTFLIGHT.md). |
| `scripts/sanitizers.sh`, `scripts/profile.sh` | The whole suite under a sanitizer, and the main flows under Instruments. See Tests. |
| `scripts/swift-test.sh` | Runs the Swift package tests, adding the framework paths the Command Line Tools need when Xcode isn't installed. |
| `scripts/ts-parity.sh` | Runs the TypeScript side on every golden case (`ts_parity.json`), on 400 seeded random purchases (`ts_random_parity.json`), on tricky card endings (`ts_last_digits.json`), on every catalog entry and option (`ts_catalog.json`) and on the My cards text and card faces (`ts_app.json`), then runs the Swift tests, which check the two sides agree word for word. |
| `project.yml` | XcodeGen spec. The generated `BestCardPicker.xcodeproj` is committed. |

## Tests

```bash
ios/scripts/swift-test.sh
```

This runs on macOS with no simulator, with full Xcode or with only the Command
Line Tools (plain `cd ios/Packages/BestCardEngine && swift test` also works
under full Xcode). It covers every golden case, full parity with the
TypeScript output (reason text, warning messages, ranking) on the golden cases
plus 400 seeded random purchases, the card-ending check against the extension,
the MapKit mapping, storage round trips and the card number guard.

```bash
cd ios && xcodebuild test -project BestCardPicker.xcodeproj -scheme BestCardPicker -destination 'platform=iOS Simulator,name=iPhone 17'
```

This runs the package tests plus the app unit tests and UI tests. It needs the
iOS platform installed (Xcode > Settings > Components, or
`xcodebuild -downloadPlatform iOS`).

```bash
ios/scripts/screenshots.sh
```

This makes the six App Store screenshots (1320 x 2868) in
`ios/build/screenshots/` on an iPhone 17 Pro Max simulator: see
[APPSTORE.md](APPSTORE.md) section 3. `ScreenshotTests` runs only from this
script; a normal `xcodebuild test` skips it.

```bash
ios/scripts/audit.sh
python3 ios/scripts/audit-frames.py ios/build/audit/light-large
```

The UI audit runs every screen and flow (`AuditTests`) in light, dark and the
largest accessibility text size on its own simulator, recording the screen and
running Apple's accessibility audit on each screen. Results go to
`ios/build/audit/<look>/`: a screenshot per step, `accessibility.txt`,
`marks.txt` and `video.mp4`; `audit-frames.py` cuts the video into frame
strips around each transition (it needs ffmpeg and Pillow). `LOOKS`, `ONLY`
and `OUT` narrow a run, and `NAME` and `TYPE` pick the simulator, such as the
smallest screen (see the script's header). It puts the simulator back to the
default look when it ends. Like the screenshots, it needs the Mac online.

```bash
ios/scripts/sanitizers.sh address "iPhone 17"
ios/scripts/sanitizers.sh thread "iPhone 17"
```

Runs the whole suite under Address Sanitizer (with Undefined Behavior
Sanitizer) or Thread Sanitizer, with the Main Thread Checker on as always. It
fails on a failed test, on a sanitizer report from the tests or the app (the
UI tests pass the app a log folder), and on any runtime warning, such as
Core Location or MapKit asking for the main thread. Results go to
`ios/build/sanitizers/<kind>/`. Run both before a release.

```bash
ios/scripts/profile.sh time "iPhone 17"
ios/scripts/profile.sh leaks "iPhone 17"
```

Runs the main flows (`FlowTests`: every Pick tile and the store search,
the Map and its list, a long My cards list, a card, the catalog and its
search, Settings, each twice) in a Release build. `time` records them with
Instruments' Time Profiler, which includes Hangs; `leaks` checks the app with
the `leaks` tool before them and once they're done, with the app still open.
Everything goes
to `ios/build/profile/`: the trace and a summary listing each hang with the
code the main thread was in, or the two leaks reports. `time` fails on a Hang
(over 500 ms); a hang that is XCTest's own element query (it runs on the app's
main thread) is labelled and not counted, and the keyboard opens once before
the recording (the first in a process loads iOS's keyboard, close to a second
on the simulator). `leaks` fails if the flows leave more leaked blocks than
there were before them, leaving out what the Objective-C runtime allocates as
iOS loads a library. A simulator can't show how a real iPhone performs, so
check scrolling on a device too.

Arguments the UI tests launch the app with (only with `-uiTesting`, which
also keeps its data apart from yours): `-fixtureCards`, `-manyCards`,
`-savedPlaces`, `-offline` and the others in `AppModel.swift`; for failure
paths, `-approximateLocation` (Precise Location off), `-mapKitError <code>`
(Apple Maps fails with that `MKError` code), `-notificationsDenied`, and
`-store <name>`, which keeps the data between launches (a fresh store
otherwise).

After the extension side changes `data/` or `src/engine`, run
`ios/scripts/ts-parity.sh`.

## Install on your iPhone

Signing needs a paid Apple Developer Program team: arrival alerts are Time
Sensitive notifications, and a free Personal Team can't sign that
entitlement. (To try the app with a free Apple ID, remove the
`com.apple.developer.usernotifications.time-sensitive` entitlement from
`project.yml` in your copy and run `xcodegen generate`; alerts then stay
silent during a Focus. Don't commit that change.)

1. Open `ios/BestCardPicker.xcodeproj` in Xcode.
2. Run `cp ios/Local.xcconfig.example ios/Local.xcconfig` and put your
   team ID in it. `Local.xcconfig` is gitignored, so the ID never
   reaches the public repo. Don't pick the team in Xcode's Signing tab: that
   writes it into the committed project. Keep the App Group
   `group.com.davidxie.bestcardpicker`. If Xcode says the bundle ID is taken,
   change `com.davidxie.bestcardpicker` (app), `.widget` (widget) and the App
   Group in `project.yml` and both `.entitlements` files to something unique,
   then run `xcodegen generate`.
3. Pick your iPhone and Run. The first time, iOS asks you to turn on
   Developer Mode in Settings > Privacy & Security.
4. On the phone, turn on Background App Refresh for Card Picker, which
   region alerts need.

To install on someone else's iPhone, use TestFlight: see
[TESTFLIGHT.md](TESTFLIGHT.md).

## How it works

- **Category grid** (Pick tab): one tap, and the answer is computed on the spot.
  The engine takes microseconds; a test checks that all 12 tiles answer in
  under 200 ms.
- **Store search** (Pick tab): type a store name ("Trader", "Circle K",
  "Chipotle") and each match shows its best card, with no location needed. It
  searches the hand-reviewed brands in `cards.json` and `merchants.json` first,
  then about 3,900 US chains bundled in `brands.json`.
- **Four tabs**: Pick (grid and store search), Map, Cards and Settings.
- **Cards**: a new install has no cards, and every answer says "Add your
  cards" until you add one. **Add a card** searches the catalog by card, bank
  or nickname ("CSP", "plat") with filters; the preview shows the card's
  rates and what it would be your pick for. Adding asks only the card's own
  questions (BofA's 3% category, an airline card's checked bag), saves at
  once with Undo, then offers "Just got it": nickname, optional last digits,
  point values and a small Open Wallet button. Each card has details, edit,
  reset to catalog rules, turn off and remove with Undo, cap switches and
  rotating-quarter activation. A catalog update shows **Update** with the
  changes; nothing changes until you choose. Card faces are drawn from the
  catalog's colours; there are no issuer images and no camera.
- **Map**: Apple Maps centered on you, with up to 12 paying places within
  200 m as pins (`MKLocalPointsOfInterestRequest`) and your saved places as
  orange stars. Tap the pin or the row for the place you're at to get its
  card, or save it (pull the list down to look again). Drag the map and tap
  **Search this area** to pick a place somewhere else (300 m), which also works
  with location off once you zoom in to a city. Distances use your region's
  units. Each place's
  category is resolved in this order: your saved choice for that place, a
  brand in `merchants.json`, a chain in the bundled `brands.json` (whole name
  only, so "Kings BBQ" is not the Kings supermarket), the MapKit category
  (PRD table), then general (the app asks once and remembers). The reason line
  says "Likely" because the category is a guess.
- **Location**: the Map tab, nearby lookups, "Which card here?" and Siri ask
  only for While Using. Always is asked only when you turn on Saved place
  alerts, the one feature that needs location with the app closed (App
  Review guidelines 5.1.1 and 5.1.5). The Map tab shows a button to the app's
  Settings page only when location is off; While Using is enough for it.
  `LocationAccess` in `LocationService.swift` decides which note shows, and
  `AppTests` covers every case.
- **Saved places** (max 20, iOS's limit, listed under the map): each place is
  a 100 m `CLMonitor.CircularGeographicCondition`. On entry the app posts a
  notification such as "Trader Joe's: use Amex Gold (4x)". Turning on Saved
  place alerts asks for notifications, then for Always location. If alerts are
  on without Always, the section says alerts need Always, with an **Open
  Settings** button: iOS shows the Always prompt only once, but the app's
  Location setting in Settings offers Always. (If location was never asked
  for, for example after Reset Location & Privacy, the button asks instead.)
  Alerts are Time Sensitive, so they can show during a Focus, and they show as
  a banner even while the app is open. The app declares no background location
  mode: `CLMonitor` relaunches it for an arrival without one. With Saved place
  alerts on, swipe a saved place left and tap Test alert to see the same
  notification without walking there. The iOS 27.2 simulator can't trigger
  real arrivals (its `CLMonitor` fails to load stored conditions), so check
  arrivals on an iPhone.
- **"Which card here?"**: checks for a saved place within 100 m, then the
  nearest MapKit place within 100 m (skipped in Offline mode). Siri, Shortcuts
  and the Action button all use the same answer. In Siri, say "Which card here
  in Card Picker" (Apple requires the app name in the phrase). There's also
  "Best card for gas in Card Picker".
- **Back Tap or Action button**: in Settings > Accessibility > Touch > Back
  Tap > Triple Tap, pick **Open Which Card Here** (listed under Card Picker;
  if it isn't, make a one-action shortcut with it in the Shortcuts app first).
  It opens the app straight on the "Which card here?" answer.
- **Widget**: shows the last place-based answer (from an arrival alert, a
  Map tap or Siri) for 2 hours, then "Which card here?". Tapping it opens
  the app's Here sheet.
- **Offline mode**: no MapKit requests at all, so the map is hidden too.
  Grid, store search, saved places, alerts and the widget keep working.

## Storage and privacy

- The source of truth is `Documents/best-card-picker.json`, written with
  `.completeFileProtection` (unreadable while the phone is locked).
- A copy lives in the App Group as `snapshot.json`, with "complete until first
  unlock" protection. It's needed because a geofence fires with the phone
  locked in your pocket, and the widget and Siri also run while locked. It
  holds card names, public earn rates, cap toggles, saved place names and
  coordinates, and the last answer. **It never holds card numbers**: only a
  nickname and optional last 4 or 5 digits (Amex shows 5) exist anywhere, and imports
  containing anything like a card number (12 or more digits) are rejected.
- The only network use is MapKit. There's no URLSession, iCloud, CloudKit,
  analytics or crash reporting. "Clear all data" in Settings wipes both files,
  your cards included.

## Store list source and license

`brands.json` is generated from the
[name-suggestion-index](https://github.com/osmlab/name-suggestion-index)
8.0.20261101 (BSD-3-Clause, copyright the OpenStreetMap name-suggestion-index
contributors; full text in `brands-LICENSE.md`). `scripts/build-brands.py` keeps
US brands, maps each OpenStreetMap tag group to a card category, applies
reviewed fixes (Walmart and Target are never grocery, convenience chains like
Circle K count as gas, dollar stores are general), and drops single dictionary
words such as "Express" unless reviewed. Brands that run several kinds of store
are flagged `verify` and the app says so. The curated `data/` files always win.
