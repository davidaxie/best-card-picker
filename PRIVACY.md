# Privacy policy: Best Card Picker

Effective December 3, 2026. Covers the Best Card Picker Chrome extension and iPhone app (including
its widget). Both are private tools that tell you which of your own credit cards earns the most at a
store.

**Short version:** the developer receives no data from you. Neither tool has accounts, servers,
analytics, ads, crash reporting or third-party code that runs in the app. Your cards and history stay
on your own device.

## What the tools store, and where

- **Your cards:** a nickname, the card's network and its public earn rates. Optionally the **last 4
  or 5 digits**, so the tools can point at the right saved card. Never a full card number, security
  code, expiry date or billing address: both tools refuse to save or import anything that looks like
  a card number.
- **Your choices:** the category you picked for a store, "cap reached" toggles and settings.
- **iPhone only:** saved places (name and coordinates) for arrival alerts, and the last answer shown
  in the widget.

The extension keeps this in Chrome's local storage on your computer (never Chrome sync). The iPhone
app keeps it in its own files on your phone, protected by iOS file protection. A copy the widget and
alerts can read while the phone is locked is shared only with the app's own widget.

## What the tools send over the network

- **Chrome extension: nothing.** Its pages are blocked from making any connection
  (`connect-src 'none'`), and its code has no network calls. The project's tests check both.
- **iPhone app: only Apple MapKit.** When you open the Map tab or ask "Which card here?", the app
  asks Apple's MapKit for places near you, which sends your location to Apple. The map also loads
  Apple's map tiles. Apple handles this under its own privacy policy. **Offline mode** in Settings
  stops every MapKit request and hides the map. Everything else keeps working: the category grid,
  store search, saved places, alerts and the widget.

Nothing is sent to the developer or to anyone else.

## What the tools look at

- **Chrome extension:** nothing until you click its toolbar icon. Then it looks at that one tab only:
  the address, the page's structure and prices, and the text of the site's saved-card list (for
  example "Visa ending in 1234"), so it can outline the best card. It never reads what you type into
  fields, never opens payment frames, and never clicks, fills in or changes anything on the page.
- **iPhone app:** your location, on the phone, to find the store you're in and to alert you when
  you arrive at a saved place. It asks for "While Using" first, then for "Always", so alerts work
  with the app closed. You can say no; the category grid and store search don't need location.
  Arrival alerts are local notifications created on the phone.

## Sharing and deleting your data

- Data leaves your device only when you export a cards file yourself, for example to move it
  between the extension and the phone. The extension leaves the last digits out of an export unless
  you tick the box that includes them. The iPhone app's export includes them if you saved them, so
  share that file only with yourself.
- **Clear all data** (in the extension's options page, and in the iPhone app's Settings) deletes
  everything the tool stored. Removing the extension or deleting the app also removes its data.

## TestFlight test builds

If you install the iPhone app through Apple's TestFlight, Apple may share with the developer crash
reports, plus any feedback and screenshots you choose to send from TestFlight, under Apple's
TestFlight terms. The app itself adds nothing to that.

## Changes and questions

Any change to this policy is committed to this public repository with a new effective date:
[github.com/davidaxie/best-card-picker](https://github.com/davidaxie/best-card-picker). For
questions, open an issue there.
