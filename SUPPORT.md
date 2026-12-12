# Best Card Picker support

Best Card Picker is an iPhone app (Home Screen name "Card Picker") that tells you which of your own
credit cards earns the most on a purchase. You add your cards from a built-in list of 56 US personal
credit cards, or create your own. Then:

- **Pick tab:** tap what you're buying (Grocery, Gas, Restaurant and more), or search for a store by
  name. You see the best card, its rate, about how many cents per dollar it earns, and the reason.
- **Map tab:** nearby places with the best card for each. Tap the place you're at.
- **Saved places:** save up to 20 stores and get a notification naming the card when you arrive.
- **Siri, widget and Control Center:** say "Which card here in Card Picker", or add the "Which card
  here?" widget. The Control Center button needs iOS 18 or later.

There is no account and no server. Your cards stay on your iPhone. See the
[privacy policy](PRIVACY.md).

## Questions

### Why does the app ask for "Always" location?

Only for **Saved place alerts**. An arrival alert has to reach you while the app is closed, and iOS
allows that only with Always. The app asks for it when you turn on the Saved place alerts switch
(Map tab, under Saved places), not before. The map and "Which card here?" use While Using. If you
say no, everything else keeps working; alerts then work only while the app is open.

### My arrival alerts don't arrive

Check each of these:

1. Map tab > Saved places: **Saved place alerts** is on, and the place has a green bell.
2. iOS Settings > Card Picker > Location: **Always**, with **Precise Location** on.
3. iOS Settings > Card Picker > Notifications: allowed.
4. If Card Picker is listed in iOS Settings > General > Background App Refresh, it is on.

To see what an alert looks like without going anywhere, turn on Saved place alerts, then swipe a
saved place left and tap **Test alert**.

### My card isn't in the list

The built-in list covers US personal credit cards. For any other card, go to Cards > Add a card,
scroll to the bottom and tap **Can't find your card? Create a custom card**. Enter its network,
rewards currency, base rate and bonus categories.

### How do I move my cards to another iPhone?

1. On the old iPhone: Settings > **Export cards.json**, then AirDrop the file or save it to Files.
2. On the new iPhone: open the file in Card Picker, or go to Settings > **Import cards.json…**.

Importing replaces the cards on the new iPhone. The file holds your cards and point values; saved
places stay on the old phone. If you saved last digits, the file includes them, so send it only to
yourself.

### A rate looks wrong or out of date

Card terms change. Open the card in the Cards tab: the bottom of the screen says where its rates
came from and when they were checked, and **Open issuer page** opens the issuer's page in Safari.
Your card agreement always wins. To fix a rate yourself, tap **Edit rules**. **Reset to catalog
rules** puts the built-in rates back. New rates arrive in app updates; when one changes a card you
hold, the card shows **Update** and nothing changes until you choose.

If a built-in rate is wrong, please email or open an issue (see Get help below) with the card
name, the category and a link to the issuer's page.

### A store has the wrong category

On the map, tap the store, then **Wrong category? Change it**. The app remembers your choice. A
store's category is a best guess: your bank decides how a purchase codes, which is why map answers
say "Likely".

### What does Offline mode do?

Settings > **Offline mode** stops every Apple Maps lookup, so no location is sent to Apple. The map
is hidden. The category grid, store search, saved places, arrival alerts and the widget keep
working.

### Can it choose my Apple Pay card?

No. iOS doesn't let apps change the Apple Pay card. The app names the card; you pick it in Wallet.

### How do I delete all my data?

Settings > **Clear all data** deletes your cards, saved places, store categories, cap switches and
settings from the iPhone. It can't be undone. Deleting the app also deletes its data. Nothing is
stored anywhere else, apart from your own iPhone backups.

## Get help

Email the support address on the
[support page](https://davidaxie.github.io/apps/best-card-picker/support/). Say which iPhone and
iOS version you have and what you expected to see. Never send a card number or card digits.

You can also open an issue at
[github.com/davidaxie/best-card-picker/issues](https://github.com/davidaxie/best-card-picker/issues).
Issues are public, so never include a card number, card digits or a location.

Best Card Picker is not affiliated with, endorsed by or sponsored by any card issuer or payment
network.
