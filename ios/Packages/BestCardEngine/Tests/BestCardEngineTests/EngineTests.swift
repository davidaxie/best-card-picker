import Foundation
import Testing
@testable import BestCardEngine

@Suite("Engine details")
struct EngineTests {
    let engine = Fixtures.engine

    @Test func normalizeMatchesBrandSpellings() {
        #expect(Engine.normalize("Trader Joe’s #552") == "trader joes 552")
        #expect(Engine.normalize("  H-E-B plus! ") == "h e b plus")
        #expect(Engine.normalize("Stop & Shop") == "stop shop")
    }

    @Test func hostExtraction() {
        #expect(Engine.merchantKey("https://Smile.Amazon.com:443/gp/cart?x=1") == .host("smile.amazon.com"))
        #expect(Engine.merchantKey("amazon.com.") == .host("amazon.com"))
        #expect(Engine.merchantKey("Trader Joe's") == .name("Trader Joe's"))
        #expect(Engine.merchantKey("St. Louis Bread Co") == .name("St. Louis Bread Co"))
        #expect(engine.merchant(for: "travelsecure.chase.com")?.match == "travelsecure.chase.com")
        #expect(engine.merchant(for: "com") == nil)
    }

    @Test func reasonText() {
        let gold = engine.recommend(PurchaseContext(category: "restaurant"))
        #expect(gold.reason == "4x at restaurants, about 8 cents per dollar")
        let bce = engine.recommend(PurchaseContext(merchant: "walmart.com", channel: .online))
        #expect(bce.reason == "3% cash back on US online retail, about 3 cents per dollar")
        // amazon.com is the Amazon brand category; the US online retail rule reaches it through the parent.
        let amazon = engine.recommend(PurchaseContext(merchant: "amazon.com", channel: .online))
        #expect(amazon.reason == "3% cash back at Amazon, about 3 cents per dollar")
        let base = engine.recommend(PurchaseContext(category: "general"))
        #expect(base.reason == "1.5x on everything else, about 3 cents per dollar")
        let ua = engine.recommend(PurchaseContext(merchant: "united.com", channel: .online))
        #expect(ua.reason == "Perk pick: free first checked bag and priority boarding on United (3x, about 3.6 cents per dollar)")
    }

    @Test func wholeWordMatchingAvoidsFalseHits() {
        // "arco" must not match "Marcos Pizza"; "shell" must not match "Shellfish".
        #expect(engine.merchant(for: "Marco's Pizza")?.match != "arco")
        #expect(engine.merchant(for: "The Shell Shop") == nil)
        #expect(engine.merchant(for: "Shellfish Shack")?.match != "shell")
        #expect(engine.merchant(for: "Costco Wholesale")?.match == "costco")
        #expect(engine.merchant(for: "Costco Gasoline")?.match == "costco gasoline")
        #expect(engine.merchant(for: "Whole Foods Market")?.category == "whole_foods")
    }

    @Test func roundingMatchesJavaScript() {
        #expect(Engine.round4(1.2 * 3) == 3.6)
        #expect(Engine.round4(0.00005) == 0.0001)
        #expect(Engine.round4(-1.7) == -1.7)
        #expect(Engine.round4(-0.00001).sign == .plus)
    }

    @Test func everyCategoryAnswersFast() {
        // Category grid must answer in under 200 ms; the engine is far below that.
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<10 {
                for category in Categories.all {
                    _ = engine.recommend(PurchaseContext(category: category, channel: .inStore))
                }
            }
        }
        #expect(elapsed < .milliseconds(200), "180 recommendations took \(elapsed)")
    }

    @Test func validatorRejectsCardNumbers() {
        // Card-shaped but built at runtime and not a real number, as in tests/validate.test.ts.
        // tests/privacy.test.ts fails on any real-looking card number in a tracked file.
        let spaced = Array(repeating: "0000", count: 4).joined(separator: " ")
        let packed = String(repeating: "1", count: 16)
        #expect(CardsValidator.containsCardNumber(spaced))
        #expect(CardsValidator.containsCardNumber("{\"note\":\"\(packed)\"}"))
        #expect(!CardsValidator.containsCardNumber("\"updated\": \"2026-11-18\", \"capUsdPerYear\": 50000"))
        let bundled = try! Data(contentsOf: BundledData.cardsURL!)
        #expect(throws: Never.self) { _ = try CardsValidator.decode(bundled) }
    }

    /// The card editor saves through validate: no text on a card may hold a
    /// card number, however it is spaced (privacyScan in src/engine/validate.ts).
    @Test func validatorRefusesACardNumberInAnyText() {
        let number = Array(repeating: "0000", count: 4).joined(separator: "  ")   // built at runtime, not a real number
        #expect(CardsValidator.validate(Fixtures.cards).isEmpty)
        let edits: [(String, (inout Card) -> Void)] = [
            ("nickname", { $0.name = "Gold \(number)" }),
            ("badge", { $0.shortCode = number }),
            ("note", { $0.note = "mine: \(number)" }),
            ("perk reason", { $0.preferredFor = [PerkPreference(category: "restaurant", reason: number)] }),
            ("rule note", { $0.rules[0].note = number }),
        ]
        for (what, change) in edits {
            var file = Fixtures.cards
            change(&file.cards[0])
            let messages = CardsValidator.validate(file).map(\.message)
            #expect(messages.contains { $0.hasSuffix("looks like a card number; card numbers are never stored.") }, "\(what)")
            #expect(!messages.joined().contains("0000  0000"), "\(what)")
        }
        var file = Fixtures.cards
        file.pointValuesCents[number] = 1
        #expect(CardsValidator.validate(file).map(\.message) == ["Point values or merchants: looks like a card number; card numbers are never stored."])
    }

    @Test func validatorMessagesNeverRepeatACardNumber() {
        let number = Array(repeating: "0000", count: 4).joined(separator: "-")
        #expect(CardsValidator.redactCardNumbers("a \(number) b") == "a [card number removed] b")
        #expect(CardsValidator.redactCardNumbers("ends 1234 - 56, 2026-12-10") == "ends 1234 - 56, 2026-12-10")
        #expect(CardsValidator.redactCardNumbers("id \(number)-") == "id [card number removed]-")
        // An in-memory file skips the raw-text check, so the messages must mask it.
        var file = Fixtures.cards
        file.cards[0].name = "Card \(number)"
        file.cards[0].currency = number
        let messages = CardsValidator.validate(file).map(\.message)
        #expect(messages == ["Card [card number removed]: no point value for [card number removed].",
                             "Card [card number removed]: looks like a card number; card numbers are never stored."])
        #expect(!messages.joined().contains(number))
        #expect(messages.contains { $0.contains("[card number removed]") })
    }

    /// SCHEMA_CHANGES.md 2026-11-19: last4 takes 4 or 5 digits (Amex shows 5).
    /// Digits here are made up.
    @Test func last4AcceptsFourOrFiveDigits() throws {
        func problems(_ last4: String) -> [CardsValidator.Problem] {
            var file = engine.file
            file.cards[0].last4 = last4
            return CardsValidator.validate(file).filter { $0.message.contains("last4") }
        }
        #expect(problems("1234").isEmpty)
        #expect(problems("12345").isEmpty)
        // The last three look like 4 digits but carry an invisible mark; a
        // Character-based check used to accept them while the extension did not.
        for bad in ["123", "123456", "12a45", "12 45", "١٢٣٤", "１２３４", "1234\u{0301}", "1234\u{FE0F}", "1\u{20E3}234"] {
            #expect(!problems(bad).isEmpty, "\(bad) should be rejected")
        }
        // An extension export carrying a 5-digit ending imports cleanly.
        var file = engine.file
        file.cards[0].last4 = "98765"
        let again = try CardsValidator.decode(try JSONEncoder().encode(file))
        #expect(again.cards[0].last4 == "98765")
    }

    /// The bundled data marks verify only the AA card's partial-coverage rules
    /// from 2027-01-24 (select streaming; Rides and Rails, where parking may not
    /// count), so these add the flags under test to a copy. tests/engine.test.ts
    /// checks the same messages on the TypeScript side.
    @Test func verifyWarningsOnFlaggedCopy() throws {
        let bundledFlags = engine.file.cards.flatMap { card in
            (card.verify ?? []).map { "\(card.id).\($0)" } + card.rules.filter { $0.verify == true }.map { "\(card.id):\($0.category)" }
        }
        #expect(bundledFlags == ["citi-aa-platinum:streaming", "citi-aa-platinum:rideshare_transit"])
        var file = engine.file
        let gold = try #require(file.cards.firstIndex { $0.id == "amex-gold" })
        let rule = try #require(file.cards[gold].rules.firstIndex { $0.category == "airline_direct" })
        file.cards[gold].rules[rule].verify = true
        let aa = try #require(file.cards.firstIndex { $0.id == "citi-aa-platinum" })
        file.cards[aa].verify = ["foreignFeePct"]
        let flagged = Engine(file: file, extraMerchants: engine.merchantLists[1])

        let delta = flagged.recommend(PurchaseContext(merchant: "delta.com", channel: .online))
        #expect(delta.cardId == "amex-gold")
        #expect(delta.warnings == [EngineWarning(code: .verifyRule, message: "Amex Gold 3x on flights booked with the airline is marked verify. Check the issuer's terms.")])
        let fallback = flagged.recommend(PurchaseContext(merchant: "united.com", channel: .online), options: .init(disabledCards: ["united-explorer"]))
        #expect(fallback.warnings.map(\.message) == ["Amex Gold 3x on flights booked with the airline is marked verify. Check the issuer's terms."])

        let abroad = flagged.recommend(PurchaseContext(merchant: "aa.com", channel: .online, currency: "GBP"))
        #expect(abroad.cardId == "citi-aa-platinum")
        #expect(abroad.warnings.first { $0.code == .verifyCard }?.message == "Citi AAdvantage Platinum Select's 0% foreign fee is marked verify.")
        let home = flagged.recommend(PurchaseContext(merchant: "aa.com", channel: .online))
        #expect(!home.warnings.contains { $0.code == .verifyCard })
    }

    /// Same text as tests/engine.test.ts: the no-fee cards are turned off here,
    /// so the message says "can be used", not "accepted".
    @Test func onlyFeeCardsLeftWarningNamesThePick() {
        let options = EngineOptions(disabledCards: ["amex-gold", "chase-sapphire-preferred", "united-explorer", "citi-aa-platinum"])
        let r = engine.recommend(PurchaseContext(category: "drugstore", channel: .inStore, foreign: true), options: options)
        #expect(r.cardId == "chase-freedom-unlimited")
        #expect(r.warnings.first { $0.code == .foreignFees }?.message == "Foreign purchase: none of your no-fee cards can be used here, so Chase Freedom Unlimited adds its 3% fee.")
    }

    /// ENGINE_SPEC.md Ranking step 0 comes before the perk step (David's rule,
    /// 2026-12-03: prioritize no fee). No bundled perk card has a fee, so this
    /// gives the AA card one.
    @Test func feeTierBeforePerk() throws {
        var file = engine.file
        let aa = try #require(file.cards.firstIndex { $0.id == "citi-aa-platinum" })
        file.cards[aa].foreignFeePct = 3
        let withFee = Engine(file: file, extraMerchants: engine.merchantLists[1])
        let abroad = withFee.recommend(PurchaseContext(merchant: "aa.com", channel: .online, currency: "GBP"))
        #expect(abroad.cardId == "amex-gold")
        #expect(abroad.basis == .bonus)
        let i = try #require(abroad.ranked.firstIndex { $0.cardId == "citi-aa-platinum" })
        #expect(i == 3) // after Gold, Sapphire Preferred and United, first of the fee cards
        #expect(abroad.ranked[i].basis == .perk)
        #expect(abroad.ranked[i].centsPerDollar == -0.1)
        #expect(withFee.recommend(PurchaseContext(merchant: "aa.com", channel: .online)).cardId == "citi-aa-platinum")
    }

    /// David's rule (2026-12-03): abroad a fee card ranks after every no-fee card,
    /// even when it earns far more after its fee. Same case as tests/engine.test.ts
    /// and the golden case foreign-fee-card-earns-more.
    @Test func noFeeFirstEvenWhenFeeCardEarnsMore() {
        let options = EngineOptions(disabledCards: ["amex-gold", "chase-sapphire-preferred"])
        let r = engine.recommend(PurchaseContext(category: "chase_travel", channel: .online, foreign: true), options: options)
        #expect(r.cardId == "citi-aa-platinum")
        #expect(r.centsPerDollar == 1.45)
        #expect(r.ranked.map(\.cardId) == ["citi-aa-platinum", "united-explorer", "chase-freedom-unlimited", "amex-blue-cash-everyday"])
        #expect(r.ranked.first { $0.cardId == "chase-freedom-unlimited" }?.centsPerDollar == 7)
    }

    /// A blank fee or base rate in the card editor is NaN and must not save
    /// (it used to save as 0). Same messages as the extension.
    @Test func blankEditorNumbersAreRefused() throws {
        #expect(CardsValidator.parseNumberInput("") == nil)
        #expect(CardsValidator.parseNumberInput("2,7") == 2.7)
        #expect(CardsValidator.parseNumberInput("0") == 0)
        #expect(CardsValidator.parseNumberInput("nan") == nil)
        #expect(CardsValidator.parseNumberInput("inf") == nil)
        #expect(CardsValidator.validate(engine.file).isEmpty)
        var file = engine.file
        let fu = try #require(file.cards.firstIndex { $0.id == "chase-freedom-unlimited" })
        file.cards[fu].foreignFeePct = .nan
        file.cards[0].baseRate = .nan
        #expect(CardsValidator.validate(file).map(\.message) == [
            "Amex Gold: enter a base rate.",
            "Chase Freedom Unlimited: enter a foreign fee, 0 if none.",
        ])
    }

    @Test func exportReimportChangesNothing() throws {
        let original = engine.file
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(original)
        let again = try CardsValidator.decode(data)
        #expect(again == original)
        for c in Fixtures.golden.cases {
            let a = engine.recommend(c.input, options: c.options ?? .init())
            let b = Engine(file: again, extraMerchants: engine.merchantLists[1]).recommend(c.input, options: c.options ?? .init())
            #expect(a == b, "\(c.id)")
        }
    }
}
