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

## 2026-12-11: Jan–Mar 2027 check

Issuer pages were not re-read (automated fetching is against their terms), so `source.checkedOn` is unchanged
on every entry. The fields below were re-checked against review and news sites, all read on 2026-12-11.

- **Rotating categories, Jan–Mar 2027: already in the catalog and confirmed, no change.**
  - Chase Freedom Flex: grocery stores (not Walmart or Target) and top streaming services, 5% on up to
    $1,500, activation 2026-12-15 to 2027-03-14. Sources:
    https://www.cnbc.com/select/chase-freedom-cash-back-calendar/ (updated 2026-09-30),
    https://www.doctorofcredit.com/chase-freedom-q1-2027-categories-grocery-streaming/ (2026-09-20),
    https://awardwallet.com/credit-cards/chase-ultimate-rewards/chase-freedom-categories/ (2026-09-15).
  - Discover it Cash Back: grocery stores (not Walmart or Target), home improvement stores and department
    stores, 5% on up to $1,500 combined, activation from 2026-12-01 (Capital One newsroom release of
    2026-12-01, as reported). Only grocery is scored; the catalog has no home improvement or department
    store category. Sources: https://awardwallet.com/news/cash-back/discover-cashback-calendar/ (2026-12-01),
    https://thepointsparty.com/articles/discover-5-percent-cash-back-categories-q1-2027 (2026-12-01).
  - Oct–Dec 2026 is unchanged for both (Discover: restaurants, entertainment, utilities per AwardWallet
    above). Remove the Oct–Dec 2026 quarters once they end on 2026-12-31 (checklist step 3).
  - **Apr–Jun 2027: not announced as of 2026-12-11** for either card (AwardWallet lists Discover's Q2–Q4
    2027 as TBD). Add them at the next refresh, around 2027-03-16.
- **Citi / AAdvantage Platinum Select, 2027-01-24 terms: confirmed, no change.** $150 fee (existing
  cardholders at renewal), 2x on EV charging, select streaming and Rides and Rails, 3x on AAdvantage
  Hotels and Cars. No source names the streaming services or says whether parking counts in Rides and Rails.
  Sources: https://thepointsguy.com/news/citi-aadvantage-platinum-select-business-refresh/ (2026-10-27),
  https://awardwallet.com/news/american-aadvantage/aadvantage-card-changes-2027/ (2026-10-27),
  https://frequentmiler.com/citi-american-airlines-platinum-select-business-changes-higher-fees-more-benefits/
  (2026-10-28). `data/cards.json` unchanged.
- **IHG One Rewards Premier: card note corrected (text only, no revision bump).** It said no new fee amount
  was published; the 2026-10-01 refresh set $150 (was $99), with existing cardholders paying it from 2027.
  Earn rates unchanged. Sources: https://thepointsguy.com/news/ihg-credit-card-refresh-2026/ (2026-10-01),
  https://upgradedpoints.com/news/ihg-credit-card-changes-2026/ (updated 2026-11-19).
- **No other fee, earn rate or application change found for a catalog card in Q4 2026.** Searched news for
  every issuer in the catalog; no catalog card closed to new applicants since Amex Green (August 2026).
  Changes found that the apps don't score, left for a later refresh: Southwest cards earn 1 tier qualifying
  point per $1 from 2027-01-01 (https://frequentmiler.com/major-southwest-changes-coming-in-2027/,
  2026-10-15); check the Priority perk "2,500 tier qualifying points per $5,000 spent" against it. The Bilt
  2027 changes (https://www.doctorofcredit.com/bilt-revamps-credit-card-rewards-in-2027-discontinuing-4-bilt-cash-for-new-applicants-more/,
  2026-10-27) are already in the catalog.
- **Revisions bumped:** none.
- **Stale check:** every entry was checked on 2026-12-10, so none is over 120 days old on 2027-01-15.
- **Still not confirmed with the issuer** (open cards, scored): the Freedom Flex Jan–Mar 2027 streaming
  list; the Chase Amazon Visa's Amazon and Whole Foods rates; the AA card's streaming and Rides and Rails
  categories; network on Capital One Venture, VentureOne, Quicksilver and Savor and on BofA Customized Cash
  and Unlimited Cash; Discover's Oct–Dec 2026 restaurant category (review sites only).
