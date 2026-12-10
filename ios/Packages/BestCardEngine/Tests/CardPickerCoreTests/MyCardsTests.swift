import Foundation
import Testing
import BestCardEngine
@testable import CardPickerCore

/// My cards on the iPhone: fresh installs, migration, Add, Remove and Undo,
/// edit, update and review, quarters and cap switches (PRD 6, 7.6, 12).
@Suite("My cards")
struct MyCardsTests {
    let catalog = CatalogFile.bundled!
    let today = "2026-12-10"

    func entry(_ id: String) -> CatalogEntry { catalog.entry(id)! }

    func linkedFixture() -> AppData {
        var d = AppData.fixture()
        d.migrate(catalog: catalog)
        return d
    }

    // MARK: Fresh install and empty state

    @Test func freshInstallStartsEmptyAndValid() {
        let d = AppData.defaults(today: today)
        #expect(d.cardsFile.cards.isEmpty)
        #expect(d.cardsFile.updated == today)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
        #expect(!d.hasEnabledCards)
        #expect(d.answer(for: PurchaseContext(category: "gas"), today: today) == nil)
        #expect(d.noAnswerText() == "Add your cards to get answers.")
        #expect(d.noAnswerText(at: "Shell") == "Add your cards to get answers.")
    }

    @Test func allCardsOffSaysTurnOneOn() {
        var d = AppData.fixture()
        for card in d.cardsFile.cards { d.setEnabled(card.id, false) }
        #expect(!d.hasEnabledCards)
        #expect(d.noAnswerText(at: "Shell") == "All your cards are turned off. Turn one on to get answers.")
        #expect(d.noCardsShortText == "Turn a card on")
        #expect(AppData.defaults().noCardsShortText == "Add your cards")
        d.setEnabled("amex-gold", true)
        #expect(d.cardsFile.cards.first { $0.id == "amex-gold" }?.enabled == nil)
        #expect(d.noAnswerText(at: "Costco") == "None of your cards is accepted at Costco.")
        #expect(d.noAnswerText() == "None of your cards is accepted there.")
    }

    // MARK: Migration

    @Test func fixtureLinksSilently() {
        var d = AppData.fixture()
        let changed1 = d.migrate(catalog: catalog)
        #expect(changed1)
        #expect(d.cardsFile.cards.allSatisfy { $0.catalogId == $0.id && $0.catalogRevision == 1 && $0.catalogEdited == nil })
        #expect(d.pendingReview == nil)
        #expect(d.cardsWithUpdates(catalog).isEmpty)
        let changed2 = d.migrate(catalog: catalog)
        #expect(!changed2, "a second launch changes nothing")
    }

    /// David's phone before the catalog: Blue Cash Everyday's 3% on gas_ev and
    /// the AA card without its 2027-01-24 rules. Both link and wait for Review.
    @Test func olderRulesLinkAndWaitForReview() throws {
        var d = AppData.fixture()
        let bce = try #require(d.cardsFile.cards.firstIndex { $0.id == "amex-blue-cash-everyday" })
        d.cardsFile.cards[bce].rules = d.cardsFile.cards[bce].rules.map { r in
            var r = r
            if r.category == "gas" { r.category = "gas_ev" }
            return r
        }
        let aa = try #require(d.cardsFile.cards.firstIndex { $0.id == "citi-aa-platinum" })
        d.cardsFile.cards[aa].rules.removeAll { $0.from != nil }
        d.migrate(catalog: catalog)
        #expect(d.pendingReview == ["citi-aa-platinum", "amex-blue-cash-everyday"])
        #expect(d.cardsFile.cards[aa].catalogEdited == true)
        #expect(d.cardsFile.cards.filter { $0.catalogEdited == true }.count == 2)
        let changed3 = d.migrate(catalog: catalog)
        #expect(!changed3)
        d.applyCatalog(to: "citi-aa-platinum", catalog: catalog)
        #expect(d.pendingReview == ["amex-blue-cash-everyday"])
        #expect(d.cardsFile.cards[aa].rules.contains { $0.from == "2027-01-24" })
        d.keepMine("amex-blue-cash-everyday", catalog: catalog)
        #expect(d.pendingReview == nil)
        #expect(d.cardsFile.cards[bce].rules.contains { $0.category == "gas_ev" }, "Keep mine keeps the rules")
    }

    /// Remembered "gas and EV charging" choices move to EV charging at a place
    /// the merchant or brand lists know as a charger, else to gas: after
    /// 2027-01-24 the AA card's EV charging rule applies there, and Blue Cash
    /// Everyday's gas 3% (its terms exclude EV charging) does not.
    @Test func gasEvPlaceChoicesSplitIntoGasAndCharging() {
        var d = AppData.fixture()
        d.placeCategories = ["shell|1.0|2.0": "gas_ev", "cafe|1.0|2.0": "restaurant", "chargepoint|1.0|2.0": "gas_ev",
                             "tesla supercharger|1.0|2.0": "gas_ev"]
        d.savedPlaces = [SavedPlace(name: "Shell", latitude: 1, longitude: 2, category: "gas_ev"),
                         SavedPlace(name: "Cafe", latitude: 1, longitude: 2, category: "restaurant"),
                         SavedPlace(name: "EVgo", latitude: 1, longitude: 2, category: "gas_ev"),
                         SavedPlace(name: "Mall garage", latitude: 1, longitude: 2, category: "gas_ev", merchant: "Electrify America")]
        let changed4 = d.migrate(catalog: nil)
        #expect(changed4)
        #expect(d.placeCategories == ["shell|1.0|2.0": "gas", "cafe|1.0|2.0": "restaurant", "chargepoint|1.0|2.0": "ev_charging",
                                      "tesla supercharger|1.0|2.0": "ev_charging"])
        #expect(d.savedPlaces.map(\.category) == ["gas", "restaurant", "ev_charging", "ev_charging"])
        let changed5 = d.migrate(catalog: nil)
        #expect(!changed5)
        #expect(PlaceKey.name(PlaceKey.make(name: "A|B", latitude: 1, longitude: 2)) == "a|b")
    }

    /// Saved places kept the category the merchant lists gave them when saved
    /// (on main, Costco was "wholesale_club" and Costco Gasoline "gas_ev"), and
    /// an explicit category beats the merchant's. They move to the category
    /// the lists now know, when it is inside the stored one, so Costco
    /// Anywhere's Costco rules apply there; your own unrelated choice stays.
    @Test func savedPlacesMoveToTheBrandCategory() throws {
        var d = AppData.defaults(today: today)
        _ = d.add(entry("costco-anywhere-visa"), choices: nil, catalog: catalog, today: today)
        d.savedPlaces = [SavedPlace(name: "Costco Wholesale", latitude: 1, longitude: 2, category: "wholesale_club", merchant: "Costco"),
                         SavedPlace(name: "Costco Gasoline", latitude: 1, longitude: 2, category: "gas_ev"),
                         SavedPlace(name: "Costco", latitude: 1, longitude: 2, category: "restaurant")]
        d.placeCategories = ["whole foods|1.0|2.0": "us_supermarket", "costco|1.0|2.0": "costco"]
        d.migrate(catalog: catalog)
        #expect(d.savedPlaces.map(\.category) == ["costco", "costco_gas", "restaurant"])
        #expect(d.placeCategories == ["whole foods|1.0|2.0": "whole_foods", "costco|1.0|2.0": "costco"])
        let store = try #require(d.answer(for: d.savedPlaces[0].context, today: today))
        #expect(store.recommendation.category == "costco")
        #expect(store.recommendation.rate == 2)
        let gas = try #require(d.answer(for: d.savedPlaces[1].context, today: today))
        #expect(gas.recommendation.rate == 5)
        let changedAgain = d.migrate(catalog: catalog)
        #expect(!changedAgain)
    }

    /// The card file builds before the catalog stored (always on iPhone),
    /// read from the extension's tests/fixtures/cards-main.json.
    func mainStoredCardsFile() throws -> CardsFile {
        let url = try #require(Bundle.module.url(forResource: "cards_main", withExtension: "json"))
        return try JSONDecoder().decode(CardsFile.self, from: Data(contentsOf: url))
    }

    /// An update from main: its stored Costco and United entries go, so the
    /// file passes the validator again (every editor Save checks it), and
    /// Costco answers come from merchants.json with Costco Anywhere's rules.
    @Test func mainStoredMerchantsMigrate() throws {
        var d = AppData.defaults(today: today)
        d.cardsFile = try mainStoredCardsFile()
        #expect(CardsValidator.validate(d.cardsFile).contains { $0.message.contains("gas_ev groups other categories") }, "main's file no longer validates as it is")
        d.migrate(catalog: catalog)
        #expect(d.cardsFile.merchants == nil)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
        #expect(d.pendingReview == ["citi-aa-platinum", "amex-blue-cash-everyday"], "main's gas_ev rules wait for Review")
        _ = d.add(entry("costco-anywhere-visa"), choices: nil, catalog: catalog, today: today)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
        let gas = try #require(d.answer(for: PurchaseContext(merchant: "Costco Gasoline"), today: today))
        #expect(gas.recommendation.category == "costco_gas")
        #expect(gas.recommendation.ranked.first { $0.cardId == "costco-anywhere-visa" }?.rate == 5)
        let store = try #require(d.answer(for: PurchaseContext(merchant: "Costco"), today: today))
        #expect(store.recommendation.category == "costco")
        #expect(store.recommendation.ranked.first { $0.cardId == "costco-anywhere-visa" }?.rate == 2)
        let changedAgain = d.migrate(catalog: catalog)
        #expect(!changedAgain, "a second launch changes nothing")
    }

    /// Re-importing an export made before the catalog works: the old entries
    /// go before the checks.
    @Test func mainExportImports() throws {
        let url = try #require(Bundle.module.url(forResource: "cards_main", withExtension: "json"))
        let file = try CardsValidator.decode(Data(contentsOf: url))
        #expect(file.merchants == nil)
        #expect(file.cards.count == 6)
    }

    /// A fresh install has no merchant entries of its own: the Costco tile,
    /// Siri's Costco answer and costco.com use merchants.json, which keeps
    /// Amex out at Costco.
    @Test func freshInstallKnowsCostco() throws {
        var d = AppData.defaults(today: today)
        for id in ["amex-gold", "chase-freedom-unlimited"] { _ = d.add(entry(id), choices: nil, catalog: catalog, today: today) }
        let store = try #require(d.answer(for: PurchaseContext(merchant: "Costco"), today: today))
        #expect(store.recommendation.category == "costco")
        #expect(store.recommendation.ranked.map(\.cardId) == ["chase-freedom-unlimited"])
        let online = try #require(d.answer(for: PurchaseContext(merchant: "costco.com", channel: .online), today: today))
        #expect(online.recommendation.category == "costco")
        #expect(online.recommendation.ranked.map(\.cardId) == ["chase-freedom-unlimited"])
    }

    /// The editor keeps a cap's period and group while its amount is cleared to
    /// be retyped; Save drops them only if the amount is still blank.
    @Test func saveDropsCapFieldsWithoutAnAmount() throws {
        var d = AppData.defaults(today: today)
        var gold = d.add(entry("amex-gold"), choices: nil, catalog: catalog, today: today).card
        let i = try #require(gold.rules.firstIndex { $0.category == "restaurant" })
        #expect(gold.rules[i].capPeriod == .year)
        gold.rules[i].capUsdPerYear = nil
        gold.rules[i].capGroup = "dining"
        d.save(gold, catalog: catalog)
        let saved = try #require(d.cardsFile.cards.first { $0.id == gold.id }?.rules[i])
        #expect(saved.capPeriod == nil && saved.capGroup == nil)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
        let bofa = d.add(entry("bofa-customized-cash"), choices: nil, catalog: catalog, today: today).card
        d.save(bofa, catalog: catalog)
        let quarterly = try #require(d.cardsFile.cards.first { $0.id == bofa.id }?.rules.first { $0.capPeriod != nil })
        #expect(quarterly.capPeriod == .quarter && quarterly.capGroup == "q" && quarterly.capUsdPerYear == 2500)
    }

    @Test func migratingMerchantsKeepsYourOwnEntries() {
        let mine = Merchant(match: "costco", category: "us_supermarket")
        let file = CardsFile(version: 1, updated: today, pointValuesCents: [:], cards: [],
                             merchants: [mine, Merchant(match: "my charger", category: "gas_ev"), Merchant(match: "united.com", category: "airline_united")])
        #expect(file.migratingMerchants().merchants == [mine, Merchant(match: "my charger", category: "gas")])
        let clean = CardsFile(version: 1, updated: today, pointValuesCents: [:], cards: [], merchants: [mine])
        #expect(clean.migratingMerchants() == clean)
    }

    /// An AppData file written before this release has no pendingReview key.
    @Test func olderStoredFileDecodes() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: JSONCoding.encoder.encode(AppData.fixture())) as? [String: Any])
        object["pendingReview"] = nil
        let back = try JSONCoding.decoder.decode(AppData.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(back == AppData.fixture())
    }

    // MARK: Add and Undo

    /// PRD 12: after adding Sapphire Reserve, the next answer for flights uses it.
    @Test func addToEmptyThenUndo() throws {
        var d = AppData.defaults(today: today)
        let added = d.add(entry("chase-sapphire-reserve"), choices: nil, catalog: catalog, today: today)
        #expect(added.card.id == "chase-sapphire-reserve")
        #expect(added.addedCurrencies == ["chase_ur"])
        #expect(d.cardsFile.pointValuesCents["chase_ur"] == catalog.currencies["chase_ur"]?.defaultCents)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
        let answer = try #require(d.answer(for: PurchaseContext(category: "airline_direct"), today: today))
        #expect(answer.card.id == "chase-sapphire-reserve")
        d.undoAdd(added)
        #expect(d.cardsFile.cards.isEmpty)
        #expect(d.cardsFile.pointValuesCents == ["cash": 1])
    }

    @Test func addNeverOverwritesAPointValueAndNumbersDuplicates() {
        var d = AppData.fixture()
        let first = d.add(entry("chase-sapphire-preferred"), choices: nil, catalog: catalog, today: today)
        #expect(first.card.id == "chase-sapphire-preferred-2")
        #expect(first.addedCurrencies.isEmpty)
        #expect(d.cardsFile.pointValuesCents["chase_ur"] == 2.0)
        d.undoAdd(first)
        #expect(d.cardsFile.pointValuesCents["chase_ur"] == 2.0, "Undo leaves a value Add didn't create")
        #expect(d.cardsFile.cards.count == 6)
    }

    /// PRD 12: BofA Customized Cash asks for the 3% category with gas first.
    @Test func addWithAnAnswer() throws {
        var d = AppData.defaults(today: today)
        let bofa = entry("bofa-customized-cash")
        #expect(bofa.options?.first?.default == ["gas"])
        let added = d.add(bofa, choices: ["choice": ["dining"]], catalog: catalog, today: today)
        #expect(added.card.catalogChoices == ["choice": ["dining"]])
        #expect(added.card.rules.contains { $0.category == "restaurant" && $0.rate == 3 })
        #expect(!added.card.rules.contains { $0.category == "gas_ev" })
        #expect(added.addedCurrencies == ["bofa_cash"])
    }

    // MARK: Remove and Undo

    @Test func removeThenUndoRestoresPositionCapsAndReview() throws {
        var d = linkedFixture()
        d.setCap(cardId: "amex-gold", category: "restaurant", reached: true)
        d.pendingReview = ["amex-gold"]
        let removed = d.removeCard("amex-gold")
        #expect(d.card("amex-gold") == nil)
        #expect(d.capState["amex-gold"] == nil)
        #expect(d.pendingReview == nil)
        d.restore(removed)
        #expect(d.cardsFile.cards.first?.id == "amex-gold")
        #expect(d.capReached(cardId: "amex-gold", category: "restaurant"))
        #expect(d.pendingReview == ["amex-gold"])
        #expect(d == {
            var e = linkedFixture()
            e.setCap(cardId: "amex-gold", category: "restaurant", reached: true)
            e.pendingReview = ["amex-gold"]
            return e
        }())
    }

    /// PRD 6.6: removing the last card is allowed and shows the empty state.
    @Test func removeAllThenUndo() {
        var d = linkedFixture()
        let order = d.cardsFile.cards.map(\.id)
        let removed = d.removeAllCards()
        #expect(d.cardsFile.cards.isEmpty)
        #expect(!d.hasEnabledCards)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
        d.restore(removed)
        #expect(d.cardsFile.cards.map(\.id) == order)
    }

    @Test func undoAfterTheSameCardWasAddedAgainKeepsBoth() {
        var d = linkedFixture()
        let removed = d.removeCard("chase-sapphire-preferred")
        _ = d.add(entry("chase-sapphire-preferred"), choices: nil, catalog: catalog, today: today)
        d.restore(removed)
        #expect(d.cardsFile.cards.map(\.id).filter { $0.hasPrefix("chase-sapphire-preferred") }.sorted()
                == ["chase-sapphire-preferred", "chase-sapphire-preferred-2"])
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
    }

    // MARK: Edit, reset, update

    @Test func editMarksEditedAndResetKeepsPersonalFields() throws {
        var d = linkedFixture()
        var gold = try #require(d.card("amex-gold"))
        gold.name = "My Gold"
        gold.last4 = "12345"
        d.save(gold, catalog: catalog)
        #expect(d.card("amex-gold")?.catalogEdited == nil, "nickname and last digits are personal")
        gold.rules[0].rate = 5
        d.save(gold, catalog: catalog)
        #expect(d.card("amex-gold")?.catalogEdited == true)
        d.applyCatalog(to: "amex-gold", catalog: catalog)
        let reset = try #require(d.card("amex-gold"))
        #expect(reset.catalogEdited == nil)
        #expect(reset.rules.first { $0.category == "restaurant" }?.rate == 4)
        #expect(reset.name == "My Gold")
        #expect(reset.last4 == "12345")
    }

    @Test func savingACustomCardFillsItsPointValue() {
        var d = AppData.defaults(today: today)
        let card = Card(id: "card-1", name: "Delta card", network: "amex", currency: "delta_skymiles", foreignFeePct: 0, baseRate: 1, rules: [])
        d.save(card, catalog: catalog)
        #expect(d.cardsFile.pointValuesCents["delta_skymiles"] == catalog.currencies["delta_skymiles"]?.defaultCents)
        #expect(d.card("card-1")?.catalogEdited == nil)
        #expect(CardsValidator.validate(d.cardsFile).isEmpty)
    }

    /// PRD 12: a test catalog with a bumped revision; Update applies it, Keep mine stops the prompt.
    @Test func updateAndKeepMine() throws {
        var bumped = catalog
        let i = try #require(bumped.cards.firstIndex { $0.catalogId == "amex-gold" })
        bumped.cards[i].revision = 2
        bumped.cards[i].card.rules[0].rate = 5
        var d = linkedFixture()
        d.setCap(cardId: "amex-gold", category: "restaurant", reached: true)
        #expect(d.cardsWithUpdates(bumped).map(\.id) == ["amex-gold"])
        let mine = try #require(d.card("amex-gold"))
        let lines = Catalog.changeLines(mine: mine, theirs: Catalog.instantiate(bumped.cards[i]), catalog: bumped, entry: bumped.cards[i], date: today)
        #expect(lines == ["Restaurants and food delivery: 4x at restaurants, up to $50,000 a year → 5x at restaurants, up to $50,000 a year"])

        var updated = d
        updated.applyCatalog(to: "amex-gold", catalog: bumped)
        #expect(updated.card("amex-gold")?.catalogRevision == 2)
        #expect(updated.card("amex-gold")?.rules[0].rate == 5)
        #expect(updated.capReached(cardId: "amex-gold", category: "restaurant"), "cap state stays")
        #expect(updated.cardsWithUpdates(bumped).isEmpty)

        var kept = d
        kept.keepMine("amex-gold", catalog: bumped)
        #expect(kept.card("amex-gold")?.catalogRevision == 2)
        #expect(kept.card("amex-gold")?.catalogEdited == true)
        #expect(kept.card("amex-gold")?.rules[0].rate == 4)
        #expect(kept.cardsWithUpdates(bumped).isEmpty)
    }

    // MARK: Dated rules, quarters and caps

    /// PRD 12: Freedom Flex with Q1 2027 activated picks it for groceries from
    /// 2027-01-01 to 2027-03-31 only.
    @Test func activatedQuarterAppliesOnlyInItsDates() throws {
        var d = linkedFixture()
        let flex = d.add(entry("chase-freedom-flex"), choices: nil, catalog: catalog, today: today).card
        d.setQuarter("2027-q1", active: true, cardId: flex.id, catalog: catalog)
        func grocery(_ date: String) -> String? { d.answer(for: PurchaseContext(category: "us_supermarket"), today: date)?.card.id }
        #expect(grocery("2026-12-31") == "amex-gold")
        #expect(grocery("2027-01-01") == flex.id)
        #expect(grocery("2027-03-31") == flex.id)
        #expect(grocery("2027-04-01") == "amex-gold")
        #expect(d.card(flex.id)?.catalogChoices?["quarters"] == ["2027-q1"])
        d.setQuarter("2027-q1", active: false, cardId: flex.id, catalog: catalog)
        #expect(grocery("2027-01-01") == "amex-gold")
        #expect(d.card(flex.id)?.catalogChoices == nil)
    }

    /// Two rotating quarters that both pay at US supermarkets keep separate
    /// switches, and only the current quarter's switch is listed.
    @Test func quartersSharingACategoryKeepTheirOwnSwitches() throws {
        var d = AppData.defaults(today: today)
        let disco = d.add(entry("discover-it-cash-back"), choices: nil, catalog: catalog, today: today).card
        d.setQuarter("2026-q4", active: true, cardId: disco.id, catalog: catalog)
        d.setQuarter("2027-q1", active: true, cardId: disco.id, catalog: catalog)
        var card = try #require(d.card(disco.id))
        card.rules = card.rules.map { r in
            var r = r
            if r.from == "2026-10-01" { r.category = "us_supermarket" }
            return r
        }
        d.save(card, catalog: catalog)
        let q4 = try #require(d.capSwitches(today: "2026-12-10").first)
        let q1 = try #require(d.capSwitches(today: "2027-02-01").first)
        #expect(q4.key == "group:q2026-4" && q1.key == "group:q2027-1")
        d.setCapSwitch(q1, reached: true, today: "2027-02-01")
        #expect(!Caps.isOn(d.capState, q4))
        d.setCapSwitch(q4, reached: false, today: "2027-02-01")
        #expect(Caps.isOn(d.capState, q1))
        #expect(rate(d, "us_supermarket", "2027-02-01") == 1)
        var fresh = d
        fresh.capState = [:]
        fresh.setCapSwitch(q4, reached: true, today: "2026-12-10")
        #expect(rate(fresh, "us_supermarket", "2027-01-02") == 5, "Q4 reached leaves Q1 at 5%")
    }

    /// Turning a quarter off takes off its rules even after they changed.
    @Test func quarterOffAfterItsRulesChanged() throws {
        var d = AppData.defaults(today: today)
        let disco = d.add(entry("discover-it-cash-back"), choices: nil, catalog: catalog, today: today).card
        d.setQuarter("2027-q1", active: true, cardId: disco.id, catalog: catalog)
        var card = try #require(d.card(disco.id))
        card.rules = card.rules.map { r in
            var r = r
            if r.from == "2027-01-01" { r.rate = 4; r.usOnly = false }
            return r
        }
        d.save(card, catalog: catalog)
        d.setQuarter("2027-q1", active: false, cardId: disco.id, catalog: catalog)
        #expect(d.card(disco.id)?.rules.contains { $0.from == "2027-01-01" } == false)
        #expect(rate(d, "us_supermarket", "2027-02-01") == 1)
    }

    /// Use catalog rules keeps a cap marked reached on the old gas_ev rule (PRD 6.8).
    @Test func reviewKeepsTheGasCap() throws {
        var d = AppData.fixture()
        let bce = try #require(d.cardsFile.cards.firstIndex { $0.id == "amex-blue-cash-everyday" })
        d.cardsFile.cards[bce].rules = d.cardsFile.cards[bce].rules.map { r in
            var r = r
            if r.category == "gas" { r.category = "gas_ev" }
            return r
        }
        d.capState = ["amex-blue-cash-everyday": ["gas_ev": CapEntry(reached: true)]]
        d.migrate(catalog: catalog)
        d.applyCatalog(to: "amex-blue-cash-everyday", catalog: catalog)
        #expect(d.capState == ["amex-blue-cash-everyday": ["gas": CapEntry(reached: true)]])
        var alone = d
        alone.cardsFile.cards = [d.cardsFile.cards[bce]]
        #expect(rate(alone, "gas", today) == 1)
    }

    @Test func answersCarryTodaysDate() throws {
        let answer = try #require(AppData.fixture().answer(for: PurchaseContext(category: "gas"), today: "2027-01-24"))
        #expect(answer.context.date == "2027-01-24")
        let given = try #require(AppData.fixture().answer(for: PurchaseContext(category: "gas", date: "2026-01-01"), today: "2027-01-24"))
        #expect(given.context.date == "2026-01-01")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(Today.string(Date(timeIntervalSince1970: 0), calendar: utc) == "1970-01-01")
        #expect(Today.string(Date(timeIntervalSince1970: 86_400 * 365 + 3_600 * 23), calendar: utc) == "1971-01-01")
        // A phone set to the Japanese or Buddhist calendar still gets Gregorian dates: rules are dated that way.
        for id in [Calendar.Identifier.japanese, .buddhist] {
            var other = Calendar(identifier: id)
            other.timeZone = TimeZone(identifier: "UTC")!
            #expect(Today.string(Date(timeIntervalSince1970: 1_796_860_800), calendar: other) == "2026-12-10", "\(id)")
        }
    }

    func rate(_ d: AppData, _ category: String, _ date: String) -> Double? {
        Engine(file: d.cardsFile).recommend(PurchaseContext(category: category, date: date), options: EngineOptions(capState: d.capState)).rate
    }

    /// One switch per cap group covers every category in it, stored once; a
    /// quarterly switch clears in the next quarter.
    @Test func sharedQuarterlyCapSwitch() throws {
        var d = AppData.defaults(today: today)
        let card = d.add(entry("bofa-customized-cash"), choices: nil, catalog: catalog, today: today).card
        let switches = d.capSwitches(today: today)
        #expect(switches.count == 1)
        let sw = try #require(switches.first)
        #expect(Set(sw.categories) == ["us_supermarket", "wholesale_club", "gas_ev"])
        d.setCapSwitch(sw, reached: true, today: today)
        #expect(d.capState[card.id] == [sw.key: CapEntry(reached: true, period: "2026-Q4")])
        for category in ["us_supermarket", "wholesale_club", "gas"] { #expect(rate(d, category, today) == 1, "\(category)") }
        d.rollCaps(today: "2026-12-31")
        #expect(Caps.isOn(d.capState, sw))
        d.rollCaps(today: "2027-01-01")
        #expect(!Caps.isOn(d.capState, sw))
        #expect(d.capState.isEmpty)
    }

    /// The arrival alert, Siri and Shortcuts answer without the app coming to
    /// the front, so a monthly cap marked in December must not count in January.
    @Test func backgroundAnswersIgnoreAnEarlierPeriodsCap() throws {
        var d = AppData.defaults(today: "2026-12-20")
        let card = d.add(entry("citi-custom-cash"), choices: nil, catalog: catalog, today: "2026-12-20").card
        let sw = try #require(d.capSwitches(today: "2026-12-20").first)
        d.setCapSwitch(sw, reached: true, today: "2026-12-20")
        let restaurant = PurchaseContext(category: "restaurant")
        #expect(d.answer(for: restaurant, today: "2026-12-28")?.recommendation.rate == 1)
        let january = try #require(d.answer(for: restaurant, today: "2027-01-03"))
        #expect(january.card.id == card.id)
        #expect(january.recommendation.rate == 5)
        #expect(d.capState[card.id] != nil, "answering leaves the stored switch for the next roll")
    }

    // MARK: Card faces

    @Test func cardFaceColours() throws {
        let d = linkedFixture()
        let gold = CardArt.of(try #require(d.card("amex-gold")), catalog: catalog)
        #expect(gold.color == "#B8860B" && gold.color2 == "#E3C565" && gold.text == "#1A1A1A")
        #expect(gold.issuer == "American Express")
        #expect(gold.accessibilityLabel == "Amex Gold, American Express")
        #expect(gold.networkText == "AMERICAN EXPRESS")

        let reserve = CardArt.of(entry("chase-sapphire-reserve"))
        #expect(reserve.accessibilityLabel == "Chase Sapphire Reserve, Visa")

        let custom = CardArt.of(Card(id: "c", name: "Mine", color: "#000000", network: "visa", currency: "cash", foreignFeePct: 0, baseRate: 1, rules: []), catalog: catalog)
        #expect(custom.issuer == nil && custom.text == "#FFFFFF" && custom.color2 == "#000000")
        let light = CardArt.of(Card(id: "c", name: "Mine", color: "#F2F2F2", network: "visa", currency: "cash", foreignFeePct: 0, baseRate: 1, rules: []), catalog: nil)
        #expect(light.text == "#1A1A1A")
        #expect(light.color2 == "#A9A9A9")
        let none = CardArt.of(Card(id: "c", name: "Mine", color: "nope", network: "visa", currency: "cash", foreignFeePct: 0, baseRate: 1, rules: []), catalog: nil)
        #expect(none.color == CardArt.customColor)
    }

    /// Every catalog face has readable text: WCAG AA large text (3:1) or better.
    @Test func everyCatalogFaceIsReadable() throws {
        for e in catalog.cards {
            let bg = [try #require(RGB(hex: e.art.color)), try #require(RGB(hex: e.art.color2))]
            let fg = try #require(RGB(hex: e.art.text))
            for b in bg {
                let hi = max(b.luminance, fg.luminance), lo = min(b.luminance, fg.luminance)
                #expect((hi + 0.05) / (lo + 0.05) >= 3, "\(e.catalogId)")
            }
        }
    }
}
