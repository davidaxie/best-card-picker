# App Store release: Best Card Picker 1.0

Everything needed to take the iPhone app from build 5 to "Submit for Review", and every App Store
Connect field ready to paste. Written on 2026-12-11, the day David decided to publish the iPhone app
on the App Store (the Chrome extension stays unpublished). For signing, uploading and TestFlight,
see [TESTFLIGHT.md](TESTFLIGHT.md).

Never commit a team ID, an Apple Account email, a phone number or the developer's legal name: this
repo is public. Those go only into App Store Connect.

Decided by David on 2026-12-11:

- App Store name **Best Card Picker**, price **Free**, **United States** storefront only, primary
  category **Finance**.
- Location: the map and lookups ask for While Using; Always is asked only when Saved place alerts
  are turned on (PRD privacy rule 6).
- Privacy policy and support pages are hosted on GitHub Pages in the shared `davidaxie/apps` repo.
  `PRIVACY.md` and `SUPPORT.md` in this repo stay the source text.

## Quick entry, in App Store Connect order

Work down this table at the keyboard. Section 2 has the long texts to paste and why each answer is
what it is. Rows marked **David** are typed into App Store Connect only, never into this repo.

Before you start: build 1.0 (3) shows as processed under TestFlight, both Pages URLs below open in a
browser, and the six screenshots are at hand (section 3).

| # | Page | Field | Enter |
|---|---|---|---|
| 1 | App Information | Name | `Best Card Picker` (rename the record if it still has its TestFlight name) |
| 2 | App Information | Subtitle | `Which credit card to use here` |
| 3 | App Information | Category | Primary **Finance**, secondary **Utilities** |
| 4 | App Information | Content Rights | **Yes**, it shows third-party content and you have the rights |
| 5 | App Information | Age Rating > Edit | **None** or **No** to every question. Expect **4+**. Made for Kids: **No** |
| 6 | App Information | License Agreement | Leave Apple's standard license |
| 7 | Pricing and Availability | Price | **Free** (USD 0.00) |
| 8 | Pricing and Availability | Availability | **United States** only |
| 9 | Pricing and Availability | Apple silicon Mac, Apple Vision Pro | Both **off** |
| 10 | App Privacy | Privacy Policy URL | `https://davidaxie.github.io/apps/best-card-picker/privacy/` |
| 11 | App Privacy | Data collection | **No, we do not collect data from this app**, then **Publish**. The label reads "Data Not Collected" |
| 12 | iOS App > 1.0 | iPhone 6.9" Display | `01-pick.png` to `06-settings.png`, in order. No other sizes are needed |
| 13 | iOS App > 1.0 | Promotional Text | Section 2 block, 154 characters |
| 14 | iOS App > 1.0 | Description | Section 2 block, 2,819 characters |
| 15 | iOS App > 1.0 | Keywords | `rewards,points,miles,cashback,cash,bonus,category,optimizer,grocery,gas,dining,travel,nearby,widget` |
| 16 | iOS App > 1.0 | Support URL | `https://davidaxie.github.io/apps/best-card-picker/support/` |
| 17 | iOS App > 1.0 | Marketing URL | Leave empty |
| 18 | iOS App > 1.0 | Copyright | `2026` and the legal name on the developer account (**David**) |
| 19 | iOS App > 1.0 | Build | **1.0 (3)**. No export compliance question: `ITSAppUsesNonExemptEncryption` is `false`. If asked anyway: **None of the algorithms mentioned above** |
| 20 | iOS App > 1.0 | App Review: Sign-in required | **Off** |
| 21 | iOS App > 1.0 | App Review: Contact | First name, last name, phone, email (**David**) |
| 22 | iOS App > 1.0 | App Review: Notes | Section 2 "Notes" block |
| 23 | iOS App > 1.0 | App Review: Attachment | Optional: a short screen recording of review steps 4 and 5 |
| 24 | iOS App > 1.0 | Version Release | **Manually release this version** |
| 25 | iOS App > 1.0 | Add for Review, then Submit for Review | Only on David's yes |

## 1. Release checklist

### Code

1. All release work is merged to `main`: the While Using and Always change, arrival alerts as Time
   Sensitive notifications without `UIBackgroundModes`, the About section in Settings, and these
   docs.
2. `CURRENT_PROJECT_VERSION` is `3` and `MARKETING_VERSION` is `1.0` in `ios/project.yml`. After a
   bump, run `cd ios && xcodegen generate` and commit `project.yml` and `BestCardPicker.xcodeproj`.
   Build 1 was rejected; build 2 (uploaded 2026-12-09) predates the card catalog, so never submit it.
3. Every check passes:

   ```sh
   npm test
   ios/scripts/swift-test.sh
   ios/scripts/ts-parity.sh
   node scripts/catalog-report.mjs --check
   ios/scripts/preflight.sh --last-uploaded 2
   cd ios && xcodebuild test -project BestCardPicker.xcodeproj -scheme BestCardPicker -destination 'platform=iOS Simulator,name=iPhone 17'
   ```

4. The location purpose strings in `ios/project.yml` match the flow: While Using for the map and
   "Which card here?", Always only for Saved place alerts.

### Pages

5. The public repo `davidaxie/apps` has GitHub Pages turned on (live since 2026-12-12), and these
   two pages load in a browser with the same facts as `PRIVACY.md` and `SUPPORT.md`:
   - https://davidaxie.github.io/apps/best-card-picker/privacy/
   - https://davidaxie.github.io/apps/best-card-picker/support/

   When `PRIVACY.md` or `SUPPORT.md` changes, update the hosted page in the same week and keep the
   effective date in step.

### Device test (real iPhone, fresh install)

6. Delete any older Card Picker build, then install build 5 from Xcode or TestFlight.
   - The app starts with no cards. Add three from Cards > Add a card.
   - The first launch opens on Cards with Add a card; every later launch opens on the Map tab. The
     Map asks for While Using only: no Always prompt at launch or from just opening the Map tab.
   - Map tab: drag the card down for the whole map and up for the full list. The map holds still,
     Apple's logo and Legal link sit just above the card, and the tab bar stays tappable. Tap the
     search field with the card down: it opens to full screen with the keyboard, and Cancel puts it
     back.
   - Map tab > Saved places > turn on Saved place alerts: iOS asks for notifications and to change
     location to Always. If you choose "Keep Only While Using", the switch shows "Arrival alerts need
     "Always" location to work while Card Picker is closed." with Open Settings; it should open Card
     Picker's page in iOS Settings. If you turn notifications down, it shows "Notifications are off
     for Card Picker, so arrival alerts can't show." with Notification Settings, which should open
     Card Picker's notification settings. Each note goes away after you fix it and come back.
   - Swipe a saved place left > Test alert: the banner shows, with the app open.
   - Turn on a Focus and tap Test alert again: the alert still shows (Time Sensitive).
   - Walk to a saved place with the app closed: the alert arrives.
   - Offline mode hides the map; the grid, store search and Test alert still work.
   - Lock Screen widget and Settings > About links.
   - Siri, "Which card here in Card Picker", with location at While Using (what most people will
     grant now): it should name the card for the store you're in. Then delete and reinstall, and ask
     Siri before opening the Map tab: it should answer or say it needs location, not hang. Review
     notes step 8 asks the reviewer to try Siri, so drop that step if either case fails.
   - Clear all data empties the app.

### Upload

7. Archive and upload build 1.0 (3) as in [TESTFLIGHT.md](TESTFLIGHT.md) step 3. With automatic
   signing, the Time Sensitive Notifications capability is added to the App ID from the
   entitlement; check it shows under the App ID at developer.apple.com if Validate complains.
8. When processing finishes, install build 5 through TestFlight (internal group) and repeat a short
   smoke test: add a card, tap a category, open the map, Test alert.

### App Store Connect

9. App Information: name, subtitle, categories, content rights, age rating (section 2).
10. Pricing and Availability: Free, United States only, Mac and Apple Vision Pro off.
11. App Privacy: privacy policy URL and "Data Not Collected" (section 2).
12. iOS App > Version 1.0: screenshots (section 3), promotional text, description, keywords,
    support URL, copyright, build 5, App Review Information, and "Manually release this version".
13. **Add for Review**, then **Submit for Review**. Apple emails each status change. After approval,
    release it by hand from the version page.

## 2. App Store Connect fields

Counts are characters, checked with a script. Apple's limits are in brackets.

### App name [30]

```
Best Card Picker
```

16 characters. If the app record still has its TestFlight name, change it under App Information.

Availability check on 2026-12-11 with the public iTunes Search API (`entity=software`, only the
search term sent), in the US, GB, CA and AU storefronts:

| Searched | Exact match | Close names found |
|---|---|---|
| Best Card Picker | none | none |
| Card Picker | **taken** ("Card Picker", Utilities, another developer) | "Card Picker Game", "CardMax: Credit Card Picker", "Before You Pay: Card Picker", "TapRight – Credit Card Picker" (CA) |
| Best Card Picker: Rewards | none | none |
| Card Picker: Which Card Here | none | "Card Picker" |
| Which Card Here | none | none |

So "Card Picker" can't be the store name, but it stays the Home Screen name (`CFBundleDisplayName`).
Apple expects the Home Screen name to be close to the store name, and it is. Siri phrases use the
Home Screen name. The
API can't see names reserved by apps that aren't live yet, so App Store Connect has the final word
when you save. Fallbacks, in order:

1. `Best Card Picker: Rewards` (25 characters)
2. `Card Picker: Which Card Here` (28 characters)

### Subtitle [30]

```
Which credit card to use here
```

29 characters. The name, subtitle and keywords are indexed together, so the keywords below repeat
none of these words.

### Categories

- Primary: **Finance** (David, 2026-12-11). It is where people look for card rewards tools.
- Secondary: **Utilities**. The app is a quick on-the-spot tool and has no shopping or banking.

### Content rights

"Does your app contain, show, or access third-party content?" Suggested answer: **Yes**, and you
have the rights. The store list comes from the name-suggestion-index under BSD-3-Clause (credited in
Settings > About), card names and earn rates are public facts, and the map is Apple's MapKit.
**Developer to confirm.**

### Age rating

Answer **None** or **No** to every question in Apple's questionnaire:

| Area | Answer | Why |
|---|---|---|
| Violence, sexual content, nudity, profanity, horror, mature themes | None | No such content. |
| Alcohol, tobacco or drugs | None | The map can name nearby bars like Apple Maps does; nothing promotes them. |
| Medical or wellness topics | None | No health content. |
| Gambling, simulated gambling, contests, loot boxes | No | Nothing to win or buy. |
| Unrestricted web access | No | No in-app browser. Issuer and About links open in Safari. |
| User-generated content, messaging or chat | No | Nothing is shared between users. |
| Advertising | No | No ads. |
| Parental controls, age assurance | No | Not needed for a 4+ app. |

Expected rating: **4+**. Made for Kids: **No**.

### Pricing and Availability

- Price: **Free** (USD 0.00). No in-app purchases.
- Availability: **United States** only.
- Turn **off** "Make this app available" for Mac (iPhone and iPad apps on Apple silicon Macs) and
  for Apple Vision Pro. Neither has been tested: saved place alerts, Always location and Lock Screen
  widgets behave differently or don't exist there. Turn them on later only after testing.
- EU trader status (Digital Services Act) is only needed to sell in EU storefronts, so it doesn't
  apply to a US-only app. If App Store Connect still asks, note that declaring as a trader
  publishes contact details on EU storefronts. **Developer to decide.**

### App Privacy

Privacy Policy URL:

```
https://davidaxie.github.io/apps/best-card-picker/privacy/
```

Live since 2026-12-12 (`davidaxie/apps` on GitHub Pages).

Data collection: "Do you or your third-party partners collect data from this app?" **No, we do not
collect data from this app.** The label then reads **Data Not Collected**. Why:

- Nothing is sent to the developer: no server, no account, no analytics, no crash reporting, no ads,
  no third-party SDKs. `tests/privacy.test.ts` checks that the Swift code has no `URLSession`,
  iCloud or network framework use.
- The only network use is Apple's MapKit (nearby places and map tiles). Those requests go to Apple
  as the platform provider, under Apple's privacy policy, and the developer never receives them.
- Arrival alerts are local notifications; there is no push server.
- A `cards.json` export goes only where the user sends it from the share sheet.
- Both privacy manifests (`ios/App/PrivacyInfo.xcprivacy`, `ios/Widget/PrivacyInfo.xcprivacy`)
  already declare no tracking, no tracking domains and no collected data types.
- Crash data that Apple shares from users who opted in comes from iOS, not from code in the app.

Tracking: **No**. **Developer to confirm these answers before publishing the label.**

### Version 1.0 page

Promotional text [170], 154 characters (can be changed later without a new build):

```
Which of your cards earns the most here? Tap a category, search a store or check the map. No account, no ads, no tracking. Your cards stay on your iPhone.
```

Description [4000], 2,819 characters:

```
Best Card Picker tells you which of your own credit cards earns the most on a purchase.

Add the cards you carry from a built-in list of 56 US personal credit cards, or create a custom card with your own rates. Then:

- Tap what you're buying, such as Grocery, Gas, Restaurant or Drugstore. You see the best card, its rate, about how many cents per dollar it earns, and a runner-up.
- Search for a store by name. About 3,000 US store chains are built in, and no location is needed.
- The Map shows places near you with the best card for each. Drag the card down to see the whole map, or search for a store or place. Tap the place you're at.
- Save up to 20 stores. When you arrive at one, a notification names the card to use.
- Ask Siri "Which card here in Card Picker", or glance at the Lock Screen widget.

HOW IT DECIDES
For each of your cards, the app takes the earn rate for the kind of purchase and multiplies it by what a point or mile is worth to you. You can change those values. It also:
- skips cards a store is known not to take,
- puts cards without a foreign transaction fee first when you pay abroad or in another currency,
- stops counting a bonus once you mark its cap as reached,
- counts rotating 5% categories only for the quarters you activated.
Every answer shows the reason in one line.

A store's category is a best guess. Your bank decides how a purchase codes, and it can differ. Answers from the map say "Likely" for that reason, and you can change a place's category.

PRIVATE BY DESIGN
- No account, no sign-in, no ads, no analytics, no tracking.
- Your cards stay on your iPhone. The app keeps a nickname and, if you want, the last 4 or 5 digits. Never a full card number.
- Nearby places come from Apple Maps. Those lookups send your location to Apple, under Apple's privacy policy. Turn on Offline mode to stop them; the category grid, store search, saved place alerts and the widget keep working.
- The map asks for location "While Using". The app asks for "Always" only if you turn on saved place alerts, so an alert can reach you with the app closed.
- Clear all data in Settings deletes everything the app stored.

GOOD TO KNOW
- The built-in list covers US personal credit cards. For a business card or a card that isn't listed, create a custom card.
- Card terms change. Each card shows where its rates came from and when they were checked, and new rates arrive in app updates. Check your card agreement before you rely on a rate; your agreement always wins.
- The app can't choose your Apple Pay card. It names the card, and you pick it in Wallet.
- Move your cards to another iPhone with a cards.json file you export and import yourself.

Best Card Picker is not affiliated with, endorsed by or sponsored by any card issuer or payment network. Card names belong to their owners.
```

The description names no issuer, network or store on purpose (Apple guideline 5.2 on third-party
marks); the app itself shows card names as plain text and draws its own card faces, with no issuer
artwork.

Keywords [100], 99 characters, comma separated, no spaces, no app names or trademarks:

```
rewards,points,miles,cashback,cash,bonus,category,optimizer,grocery,gas,dining,travel,nearby,widget
```

Support URL (live since 2026-12-12):

```
https://davidaxie.github.io/apps/best-card-picker/support/
```

Marketing URL: leave empty.

Copyright, 27 characters with the placeholder. Put the developer's legal name as it appears on the
Apple Developer account, in App Store Connect only:

```
2026 <DEVELOPER LEGAL NAME>
```

Build: **1.0 (3)**. Export compliance asks nothing: `ITSAppUsesNonExemptEncryption` is already
`false` in `ios/App/Info.plist`.

Version release: **Manually release this version**.

### App Review Information

- Sign-in required: **off** (there are no accounts).
- Contact: first name, last name, phone and email, typed into App Store Connect only.
- Attachment: optional. A short screen recording of step 4 and 5 below can save a round trip.

Notes [4000], 2,347 characters:

```
No account and no sign-in. A fresh install has no cards, so start with step 1.

1. A fresh install opens on the Cards tab with Add a card showing. Tap any card > Add to My cards > Done. Add two or three cards (the + button on the Cards tab) so each answer has a runner-up.
2. Pick tab > tap a category such as Grocery. The best card, its rate and the reason appear above the grid. You can also type a store name in the search field.
3. Map tab (the first tab) > allow location "While Using". Nearby places appear as pins and in the card over the map; drag the card down to see the whole map. Tap one to see its card (if the app asks what kind of place it is, pick one and tap it again), then tap "Save this place for arrival alerts". If no places show up where you are, tap + (Save this spot), type any name and tap Save.
4. Map tab, Saved places section at the end of the card's list > turn on "Saved place alerts". Only this switch asks for "Always" location (and for notifications). Arrival alerts must work while the app is closed, so they need Always; the map and every other feature use While Using only. Declining Always keeps everything else working. Alerts are Time Sensitive so they show through Focus at the register.
5. To see an arrival alert without traveling: with Saved place alerts on, swipe a saved place left > Test alert. It runs the same code as a real arrival, and the same notification appears as a banner, even with the app open.
6. Settings > Offline mode stops every Apple MapKit request. The Map tab then shows a notice instead of the map; the category grid, store search, saved places and alerts keep working.
7. Widget: add the "Which card here?" widget from Card Picker to the Lock Screen or Home Screen. It shows the last place answer for 2 hours.
8. Siri, once step 3 has allowed location: "Which card here in Card Picker" names the card for the nearest store within 100 m, or says none was found. "Best card for gas in Card Picker" needs no location.

Network and data: the only network use is Apple MapKit (nearby places and map tiles). There is no server, no analytics and no third-party code; nothing is sent to the developer. The app does not connect to banks, move money, offer credit or store card numbers: it compares public earn rates for the cards the user adds. It is not affiliated with any card issuer.
```

## 3. Screenshots

iPhone only, so only the 6.9-inch set is needed: **1320 x 2868** portrait PNG (iPhone 17 Pro Max
simulator). Apple scales it for smaller iPhones. Make the set with:

```sh
ios/scripts/screenshots.sh
```

`ios/scripts/screenshots.sh 6.3` makes the same six at 1206 x 2622 (iPhone 17 Pro simulator, in
`ios/build/screenshots-6.3/`) if a 6.3-inch set is wanted too.

It saves `01-pick.png` to `06-settings.png` in `ios/build/screenshots/` (gitignored) and checks
each size. It uses an iPhone 17 Pro Max simulator named "BCP shots 6.9" (created the first time),
sets a 9:41 status bar, light mode and the default text size, puts the simulator in Portland's
Hollywood District (a public shopping area), grants Always location, then runs only
`ScreenshotTests` (`ios/UITests/ScreenshotTests.swift`). The tests launch the app with the six
sample cards (`-fixtureCards`) valued at the catalog's point values, as a new user gets them
(`-catalogPointValues`), and three saved stores in that area (`-savedPlaces`). They pan the map
about 100 m west, where Apple Maps labels only stores and streets (a clinic to the east carries a
doctor's name). The map needs the network, and Apple's places and labels can change, so look at
every image before you upload it. Upload in this order:

| # | File | Screen | What it shows | Caption (optional) |
|---|---|---|---|---|
| 1 | `01-pick.png` | Pick tab | Grocery tapped: the answer card (badge, card name, rate, cents per dollar, reason, runner-up) above the grid. | The best card for what you're buying |
| 2 | `02-store-search.png` | Pick tab, store search | "Wal" typed and Walgreens tapped: its answer above the matching stores, each with its card badge and rate. | Search about 3,000 US store chains |
| 3 | `03-map.png` | Map tab | Pins around a shopping street above the half-screen card, whose "Where are you?" list has a card per place. | Nearby places, each with its best card |
| 4 | `04-arrival-alert.png` | Map tab, card at full screen | The three saved places and the arrival banner from Test alert at the top. | An alert when you arrive at a saved store |
| 5 | `05-my-cards.png` | Cards tab | My cards with six drawn card faces and their earn lines. | Add your cards from 56 US cards |
| 6 | `06-settings.png` | Settings | Offline mode on, Cash back wins ties and the point values. The Lock Screen widget can't be placed reliably in the simulator, so Settings stands in for it. | No account. No ads. No tracking. |

Keep these rules when you change the tests:

- Sample data only: catalog cards with their default nicknames and no last digits. No real names,
  no real card digits.
- The simulator location is a public shopping area, never a home address, and the map's labels
  name businesses and streets, never a person.
- No captions in the images. Captions, if added later, name no issuer, network or store.
- The simulator can't fire real arrivals; Test alert shows the same banner.

## 4. To decide or confirm

- Content rights answer (section 2): Yes, with rights.
- App Privacy answers: Data Not Collected, no tracking.
- EU trader status, if App Store Connect asks.
- Copyright line: the legal name on the developer account.
- Support contact (decided 2026-12-11, address chosen 2026-12-12): an app-support Gmail address
  shared with David's other app, for guideline 1.5. The hosted support and privacy pages show it,
  with GitHub Issues as a second option. `AppLinks.supportEmail` in
  `ios/App/Views/AboutView.swift` has it too, so About shows an Email support row from build 4 on;
  build 3 has no row.
- Finance category: App Review is strict with finance apps from individual developers (guideline
  5.1.1(ix)) when they offer banking or lending. This app does neither, and the review notes say so.
  If Review still objects, Utilities as primary is the fallback.
- Settings > About links to the hosted pages (`AppLinks` in `ios/App/Views/AboutView.swift`). The
  Pages site must be live before any build goes to external testers or App Review, or both links
  open a 404. If the repo name changes, update `AppLinks` and its test in `AppTests.swift`.
