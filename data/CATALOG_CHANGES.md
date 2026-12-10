# Card catalog changes

Append only, newest at the bottom: one entry per catalog release (PRD 9.5). Each entry says what changed,
where it was read and when, and which revisions were bumped. `node scripts/catalog-report.mjs --check`
compares `data/catalog.json` with the last commit and fails if a card's earn data changed without a
revision bump.

Rules: a refresh that finds nothing new updates `source.checkedOn` only. A change to what a card earns
or how it ranks (`card`, `options`, `quarters`) bumps that entry's `revision`, which offers Update to
everyone holding the card. Entries are never removed; a card that stops being offered becomes
`closed_to_new` or `discontinued`.

## 2026-12-10: first catalog

- **56 personal cards**, every entry at revision 1 and checked on 2026-12-10 against its issuer's page or
  terms (`source.url` in each entry; 7 entries also rely on other sources and are marked `mixed`).
- **Dated changes shipped in advance:** the Citi AAdvantage Platinum Select's new terms from 2027-01-24
  (2x EV charging, streaming and "Rides and Rails"; 3x AAdvantage Hotels and Cars; annual fee $99 → $150).
  The switch happens on the day without a new build.
- **Ended before release:** the IHG One Rewards Premier's 5x on all other travel ends 2026-12-31, so the
  catalog ships without it; from 2027 its 5x travel covers direct flights and car rentals only.
- **Rotating categories:** Chase Freedom Flex and Discover it Cash Back for Oct–Dec 2026 and Jan–Mar 2027.
  Next refresh around 2027-03-16 for Apr–Jun 2027.
- **Closed to new applicants:** Amex Green, Citi Custom Cash.
- **Search alias only:** AAdvantage Aviator Red. Its accounts became the Citi AAdvantage Platinum Select in
  April 2026, so searching "aviator" finds that card.
- **Not confirmed with the issuer** (release notes per PRD 9.2; shown as "Not confirmed" in the apps):
  network on Capital One Venture, VentureOne, Quicksilver and Savor and on BofA Customized Cash and
  Unlimited Cash; the Amazon and Whole Foods rates on the Chase Amazon Visa (Chase's footnote and card page
  disagree); the AA card's streaming and Rides and Rails categories (Citi hasn't defined them yet).
