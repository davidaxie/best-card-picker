# Share the iPhone app through TestFlight

Steps for the day Apple approves the paid Apple Developer Program membership.
Do them on the Mac that has Xcode. Nothing here can be done with a free
Personal Team. Never commit a team ID, an Apple Account email or a tester's
email: this repo is public.

## 0. Before you start

1. Check the membership is active: [developer.apple.com/account](https://developer.apple.com/account)
   no longer says Pending, and Membership details shows a Team ID (10
   characters) for your own name, not "(Personal Team)". If Xcode lists a paid
   team under someone else's name, don't use it.
2. In [App Store Connect](https://appstoreconnect.apple.com) > Business, accept
   any agreement it asks for. A free TestFlight app needs no Paid Apps
   agreement or banking.
3. In Xcode > Settings > Accounts, sign in with the same Apple Account. The paid
   team appears next to the Personal Team.
4. Get the code up to date:

   ```sh
   cd ~/Desktop/Projects/best-card-picker
   git status
   git pull
   ```

   This Mac may still hold uncommitted paid-team edits from 2026-11-19
   (time-sensitive notification entitlement, `UIBackgroundModes` location,
   `.timeSensitive` alerts). Read them with `git diff ios/`. They were written
   for exactly this day: put them on a branch, open a PR and merge it before
   you archive, so the build matches the repo.
5. Run the pre-flight check (no Xcode needed, read-only):

   ```sh
   ios/scripts/preflight.sh
   ```

   It checks that the plists and privacy manifests parse, that the build
   numbers come from `project.yml`, the bundle IDs and App Group, and that no
   team ID is in a committed file. Fix every FAIL line before you archive.
   Until step 1 is done it warns that `Local.xcconfig` is missing; that's
   expected.

## 1. Point signing at the paid team

```sh
cd ios
cp -n Local.xcconfig.example Local.xcconfig   # skip if it already exists
```

Edit `ios/Local.xcconfig` so it reads:

```
DEVELOPMENT_TEAM = YOUR10CHARID
```

Then check the file is still ignored (this prints the matching rule):

```sh
git check-ignore -v Local.xcconfig
```

Open `ios/BestCardPicker.xcodeproj`. In Signing & Capabilities, both the
BestCardPicker and BestCardWidget targets should show the paid team with
"Automatically manage signing" on. Don't choose the team from that menu: it
writes the ID into the committed project file. If the team is wrong there,
fix `Local.xcconfig` and reopen the project.

Run the app once on your iPhone (Product > Run). This lets Xcode register the
bundle IDs `com.davidxie.bestcardpicker` and `.widget`, the App Group
`group.com.davidxie.bestcardpicker` and any extra capabilities on the paid
team. If Xcode says a bundle ID isn't available, follow "Install on your
iPhone" in `ios/README.md` to change the prefix in `project.yml`, then
`xcodegen generate`.

## 2. Create the app record

App Store Connect > Apps > + > New App:

| Field | Value |
|---|---|
| Platforms | iOS |
| Name | Any name not already on the App Store, for example "Best Card Picker Private". Testers see it; the public never does unless you submit for App Store review. |
| Primary language | English (U.S.) |
| Bundle ID | `com.davidxie.bestcardpicker` (it shows up after step 1; if not, add it at developer.apple.com > Certificates, Identifiers & Profiles > Identifiers) |
| SKU | `bestcardpicker-ios` (any unique text; only you see it) |
| User access | Full Access |

## 3. Archive and upload

1. Build number: `CURRENT_PROJECT_VERSION` in `ios/project.yml`. Build 1
   was uploaded on 2026-12-09 and rejected (it was still marked as an iPad
   app; the app is now iPhone only), so the first accepted upload is build 2.
   Every later upload needs a higher number: bump it there,
   run `cd ios && xcodegen generate`, and commit `project.yml` and
   `BestCardPicker.xcodeproj`. Both `App/Info.plist` and `Widget/Info.plist`
   read `CFBundleVersion` from `$(CURRENT_PROJECT_VERSION)` and
   `CFBundleShortVersionString` from `$(MARKETING_VERSION)`, so the app and
   the widget always carry the same numbers (App Store Connect rejects a
   build where they differ). Change `MARKETING_VERSION` only for a new
   version string such as 1.1. Before each later upload, run
   `ios/scripts/preflight.sh --last-uploaded N`, with N the highest build
   number TestFlight shows. It fails if the new number isn't higher, or if the
   project wasn't regenerated after the bump.
2. In Xcode pick the BestCardPicker scheme and the destination
   "Any iOS Device (arm64)".
3. Product > Archive. The Organizer opens when it finishes.
4. Select the archive > Validate App (catches signing and Info.plist problems
   early) > then Distribute App > App Store Connect (some Xcode versions label
   it "TestFlight & App Store"). Don't pick "TestFlight Internal Only": those
   builds can't go to external testers like Dad. Keep automatic signing and
   symbol upload on.
5. Wait for the "has completed processing" email (usually under an hour).
   `ITSAppUsesNonExemptEncryption` is already `false` in Info.plist, so there
   is no export compliance question. The app and the widget each ship a
   `PrivacyInfo.xcprivacy` declaring their UserDefaults use (reasons CA92.1
   and 1C8F.1, for the App Group). If Apple's email lists ITMS-91053 for
   another API, add that API and its reason to both files.

## 4. Test it yourself first (internal group, no review)

Apple asks for an internal group before external testing.

1. App Store Connect > your app > TestFlight > Internal Testing > + > name it
   "Me", add yourself, add the build.
2. On your iPhone install TestFlight from the App Store, accept the invite and
   install. Do the checks in `ios/README.md` once more on this build (Map tab,
   Always location, a saved-place alert with the app closed, widget). Also
   swipe a saved place left > Test alert with the app open: a banner should
   appear.

## 5. Invite Dad (external group, needs TestFlight App Review)

1. TestFlight > Test Information. Fill in:
   - Beta App Description: "Private tool that names which of your credit
     cards earns the most at a store. No account, no server, no card numbers."
   - Feedback Email: an address you read.
   - Beta App Review contact: your name, phone and email.
   - Sign-in required: off (there are no accounts).
   - Review notes: "Location is used only on the device to find the store
     you're in and to alert at saved places. To try it: Pick tab > tap a
     category; Map tab > allow location > tap a pin. Offline mode in Settings
     stops all MapKit lookups."
   - Privacy Policy URL, if it asks:
     https://github.com/davidaxie/best-card-picker/blob/main/PRIVACY.md (covers the
     extension and the app; `tests/privacy.test.ts` checks the rules it states).
2. TestFlight > + next to External Testing > group name "Family" > Create.
3. In that group: + next to Testers > Email > Dad's Apple Account email > Next.
4. Add Builds > pick the build > What to Test: "First build. Add your own cards
   in Settings > My cards." > Submit Review.
5. The first build gets a full TestFlight App Review, usually within a day or
   two. Later builds of the same version may skip the full review. Apple
   emails you when it's approved, and the invite goes to Dad then.

## 6. On Dad's iPhone

1. iOS 17 or later (the app's minimum).
2. Install TestFlight from the App Store.
3. Open the invite email on the iPhone > View in TestFlight > Accept > Install.
4. Open Card Picker. The bundled cards are yours, so go to Settings > My cards
   and turn off or edit the cards he doesn't have (or AirDrop him a
   `cards.json` he can import). Allow location; choose Always if he wants
   arrival alerts.

## Keep it working

- Each build stops working 90 days after upload. Upload a new one (bumped
  build number) before then; TestFlight shows the days left.
- The paid membership renews yearly. If it lapses, TestFlight builds stop
  working.
- Don't put real card numbers anywhere: the app only ever needs the last 4 or
  5 digits, and only on the device.
