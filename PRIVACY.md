# Privacy policy: Best Card Picker

Effective December 11, 2026. This policy covers:

- the **Best Card Picker iPhone app** on the App Store (its Home Screen name is "Card Picker"),
  including its widgets, Siri and Shortcuts actions;
- the **Best Card Picker Chrome extension**, which is not published in the Chrome Web Store. You
  build it from this repository and load it yourself.

Both tools tell you which of your own credit cards earns the most on a purchase.

**Short version:** the developer collects no data from you. Neither tool has accounts, servers,
analytics, ads, tracking, crash reporting or third-party code. Your cards and settings stay on your
own device. The iPhone app's only network use is Apple's MapKit, for the map and nearby places, and
Offline mode turns that off.

## What the tools store, and where

- **Your cards:** a nickname, the card's network, its public earn rates and any edits you make.
  Optionally the **last 4 or 5 digits**, so the tools can point at the right card. Never a full card
  number, security code, expiry date or billing address: both tools refuse to save or import
  anything that looks like a card number.
- **Your choices:** the category you picked for a store, "cap reached" switches, the rotating
  quarters you activated, point values and settings.
- **iPhone only:** saved places (name, category and coordinates) for arrival alerts, the category
  you chose for a store on the map (its name and coordinates), and the last place-based answer, so
  the widget can show it.

**iPhone app.** Everything is kept in the app's own files on your iPhone. The main file uses iOS
complete file protection, so it can't be read while the phone is locked. Arrival alerts, the widget
and Siri also run while the phone is locked, so a copy of the same data, plus the last answer, is
kept in the app's App Group container with "until first unlock" protection. Only the app and its
own widget can read that copy. The app doesn't use iCloud. Like other app data, its files are part
of your iPhone backups (iCloud Backup or a computer backup) if you have them turned on; those
backups belong to your Apple Account and the developer can't read them.

**Chrome extension.** Everything is kept in Chrome's local storage on your computer, never in
Chrome sync. Saved last digits are kept apart from your cards.

## What the tools send over the network

- **Chrome extension: nothing.** Its pages are blocked from making any connection
  (`connect-src 'none'`), and its code has no network calls. The project's tests check both.
- **iPhone app: only Apple MapKit.** When you open the Map tab, or ask "Which card here?" (in the
  app, with Siri, Shortcuts or Control Center) while you're not at a saved place, the app asks
  Apple's MapKit for places near you. That sends your location to Apple. The map also loads Apple's
  map tiles. Apple handles these requests under its own privacy policy
  ([apple.com/legal/privacy](https://www.apple.com/legal/privacy/)). **Offline mode** in Settings
  stops every MapKit request and hides the map. Everything else keeps working: the category grid,
  store search, saved places, arrival alerts and the widget.
- **Links:** a card's "Open issuer page" and the links in the app's Settings open in Safari, outside
  the app, and only when you tap them. "Open Wallet to add it to Apple Pay" opens Apple Wallet's own
  screen; the app sees nothing from it.

Nothing is sent to the developer or to anyone else.

## Location (iPhone app)

- The app uses your location on the phone to show nearby places on the map, answer "Which card
  here?" and alert you when you arrive at a saved place.
- The Map tab and "Which card here?" ask for **While Using**.
- The app asks for **Always** only when you turn on **Saved place alerts**, because an arrival
  alert has to work while the app is closed. iOS then watches your saved places (up to 20, an alert
  within about 100 m of each) and wakes the app when you arrive. Turn the alerts off and the app
  stops watching.
- You can say no to either. The category grid and store search need no location at all.
- The app keeps no history of where you've been. It stores coordinates only for places you save and
  for stores whose category you set yourself.
- Arrival alerts are local notifications created on the phone. There is no push server. They are
  marked Time Sensitive so they can show while a Focus is on; you can change that in iOS Settings.

## What the Chrome extension looks at

Nothing until you click its toolbar icon. Then it looks at that one tab only: the address, the
page's structure and prices, and the text of the site's saved-card list (for example "Visa ending
in 1234"), so it can outline the best card. It never reads what you type into fields, never opens
payment frames, and never clicks, fills in or changes anything on the page.

## Sharing and deleting your data

- Apart from the MapKit lookups and your own iPhone backups described above, data leaves your
  device only when you export a cards file yourself, for example to move your cards to another
  iPhone or between the extension and the phone. The file holds your cards and point values, not
  your saved places. The extension leaves the last digits out unless you tick the
  box that includes them. The iPhone app's export includes them if you saved them, so share that
  file only with yourself.
- **iPhone app:** Settings > **Clear all data** deletes your cards, saved places, store categories,
  cap switches, settings, the widget's copy and any pending alerts. Deleting the app also deletes
  its data.
- **Chrome extension:** **Clear all data** on the options page deletes per-site choices, cap
  switches, settings and saved last digits. **Remove all cards** deletes your cards. Removing the
  extension deletes everything it stored.

## Apple services

Siri requests, TestFlight and App Store downloads are handled by Apple under its own terms and
privacy policy. If you install a TestFlight test build, Apple may share crash reports, and any
feedback or screenshots you choose to send, with the developer. If you turned on Share With App
Developers in iOS Settings, Apple may share crash data with the developer. The app adds nothing to
either.

## Children

The tools are not directed at children, and they collect no data from anyone.

## Changes and questions

Any change to this policy is committed to this public repository with a new effective date:
[github.com/davidaxie/best-card-picker](https://github.com/davidaxie/best-card-picker). For
questions, email the support address on the
[support page](https://davidaxie.github.io/apps/best-card-picker/support/), or open an issue at
[github.com/davidaxie/best-card-picker/issues](https://github.com/davidaxie/best-card-picker/issues).
Issues are public, so never include a card number, card digits or a location.
