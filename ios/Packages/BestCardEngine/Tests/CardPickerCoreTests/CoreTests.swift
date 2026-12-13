import Foundation
import MapKit
import Testing
import BestCardEngine
@testable import CardPickerCore

@Suite("iPhone core")
struct CoreTests {
    let data = AppData.fixture()

    @Test func fixtureLoadsBundledCards() {
        #expect(data.cardsFile.cards.count == 6)
        #expect(!DefaultData.merchants().isEmpty)
    }

    @Test func mapKitCategoryTable() {
        #expect(PlaceCategoryMapper.engineCategory(for: .restaurant) == "restaurant")
        #expect(PlaceCategoryMapper.engineCategory(for: .cafe) == "restaurant")
        #expect(PlaceCategoryMapper.engineCategory(for: .foodMarket) == "us_supermarket")
        #expect(PlaceCategoryMapper.engineCategory(for: .gasStation) == "gas")
        #expect(PlaceCategoryMapper.engineCategory(for: .evCharger) == "ev_charging")
        #expect(PlaceCategoryMapper.engineCategory(for: .pharmacy) == "drugstore")
        #expect(PlaceCategoryMapper.engineCategory(for: .hotel) == "hotel_direct")
        #expect(PlaceCategoryMapper.engineCategory(for: .publicTransport) == "rideshare_transit")
        #expect(PlaceCategoryMapper.engineCategory(for: .carRental) == "rental_car")
        #expect(PlaceCategoryMapper.engineCategory(for: .store) == nil)
    }

    @Test func brandBeatsMapKitCategory() {
        // Walmart shows up in MapKit as a foodMarket, but it codes as general.
        let r = PlaceCategoryMapper.resolve(name: "Walmart Supercenter", poi: .foodMarket, rememberedCategory: nil, engine: data.engine)
        #expect(r.source == .brand)
        #expect(r.category == "general")
        let tj = PlaceCategoryMapper.resolve(name: "Trader Joe's", poi: .store, rememberedCategory: nil, engine: data.engine)
        #expect(tj.category == "us_supermarket")
        let unknown = PlaceCategoryMapper.resolve(name: "Joe's Hardware", poi: .store, rememberedCategory: nil, engine: data.engine)
        #expect(unknown.source == .unknown && unknown.category == "general")
        let remembered = PlaceCategoryMapper.resolve(name: "Joe's Hardware", poi: .store, rememberedCategory: "drugstore", engine: data.engine)
        #expect(remembered.category == "drugstore")
    }

    @Test func costcoRecommendsFreedomUnlimited() {
        let place = SavedPlace(name: "Costco Wholesale", latitude: 37.0, longitude: -122.0, category: "wholesale_club")
        let answer = data.answer(for: place.context)
        #expect(answer?.card.id == "chase-freedom-unlimited")
    }

    @Test func gasGridAnswerText() {
        let answer = data.answer(for: PurchaseContext(category: "gas", channel: .inStore))!
        #expect(answer.headline == "Chase Sapphire Preferred · 3x · 6.0 cents per dollar")
        #expect(answer.notificationText(placeName: "Shell") == "Shell: use Chase Sapphire Preferred (3x)")
    }

    @Test func likelyPrefixForMapKitAnswers() {
        let answer = data.answer(for: PurchaseContext(category: "restaurant", merchant: "Some Cafe", channel: .inStore), likely: true)!
        #expect(answer.reasonLine == "Likely 4x at restaurants, about 8 cents per dollar")
    }

    @Test func capToggleFallsBackToBase() {
        var d = data
        d.setCap(cardId: "amex-gold", category: "restaurant", reached: true)
        #expect(d.capReached(cardId: "amex-gold", category: "restaurant"))
        #expect(d.answer(for: PurchaseContext(category: "restaurant"))?.card.id == "chase-sapphire-preferred")
        d.setCap(cardId: "amex-gold", category: "restaurant", reached: false)
        #expect(d.capState.isEmpty)
    }

    @Test func savedPlaceRadius() {
        var d = data
        let tj = SavedPlace(name: "Trader Joe's", latitude: 37.7749, longitude: -122.4194, category: "us_supermarket")
        d.savedPlaces = [tj]
        #expect(d.savedPlace(nearLatitude: 37.7753, longitude: -122.4194)?.id == tj.id)   // ~45 m
        #expect(d.savedPlace(nearLatitude: 37.7779, longitude: -122.4194) == nil)          // ~330 m
    }

    @Test func storeRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var d = data
        d.offlineMode = true
        d.placeCategories["x|1|2"] = "drugstore"
        let store = DocumentStore(directory: dir)
        try store.save(d)
        #expect(store.load() == d)
        let snap = SnapshotStore(directory: dir)
        let s = SharedSnapshot(appData: d, lastAnswer: d.answer(for: .init(category: "gas"))?.lastAnswer(placeName: "Shell", date: Date(timeIntervalSince1970: 0)))
        try snap.save(s)
        #expect(snap.load() == s)
    }

    /// No data lost upgrading from build 3: these are the files build 3's
    /// storage code saved (made at 7fc833f with every field set). Today's
    /// code reads every field and writes the file back byte for byte.
    @Test func readsEverythingBuild3Saved() throws {
        let fileURL = try #require(Bundle.module.url(forResource: "build3_best-card-picker", withExtension: "json"))
        let bytes = try Data(contentsOf: fileURL)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try bytes.write(to: dir.appendingPathComponent(DocumentStore.fileName))
        let saved = try #require(try DocumentStore(directory: dir).read())

        #expect(saved.cardsFile.cards.count == 6)
        #expect(saved.cardsFile.cards.allSatisfy { $0.catalogId != nil })
        #expect(saved.cardsFile.cards[0].name == "Gold")
        #expect(saved.cardsFile.cards[0].last4 == "1005")
        #expect(!saved.cardsFile.cards[1].isEnabled)
        #expect(saved.capReached(cardId: "amex-gold", category: "restaurant"))
        #expect(saved.capState["amex-blue-cash-everyday"]?["us_supermarket"]?.period == "2026-Q4")
        #expect(!saved.preferCashOnTie)
        #expect(saved.offlineMode)
        #expect(saved.savedPlaceAlerts)
        #expect(saved.savedPlaces.map(\.name) == ["Trader Joe's", "76"])
        #expect(saved.savedPlaces[0].merchant == "Trader Joe's")
        #expect(saved.placeCategories.count == 2)
        #expect(saved.pendingReview == ["amex-blue-cash-everyday"])
        #expect(try JSONCoding.encoder.encode(saved) == bytes, "nothing dropped or renamed")

        let snapshotURL = try #require(Bundle.module.url(forResource: "build3_snapshot", withExtension: "json"))
        let snapshotBytes = try Data(contentsOf: snapshotURL)
        let snapshot = try JSONCoding.decoder.decode(SharedSnapshot.self, from: snapshotBytes)
        #expect(snapshot.appData == saved)
        #expect(snapshot.liveAnswer?.cardName == "Gold", "the widget keeps showing the last answer")
        #expect(try JSONCoding.encoder.encode(snapshot) == snapshotBytes)
    }

    /// Only bytes that aren't JSON are damaged (set aside and replaced). JSON
    /// this build can't read, such as a newer version's, must be left alone.
    @Test func tellsDamagedFromUnsupported() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DocumentStore(directory: dir)
        func outcome(_ bytes: Data) throws -> String {
            try bytes.write(to: store.url)
            do {
                _ = try store.read()
                return "read"
            } catch DocumentStore.LoadError.damaged {
                return "damaged"
            } catch DocumentStore.LoadError.unsupported {
                return "unsupported"
            }
        }
        var newer = AppData.fixture()
        newer.schema = AppData.currentSchema + 1
        #expect(try outcome(Data()) == "damaged")
        #expect(try outcome(Data([0xFF, 0x00, 0x13])) == "damaged")
        #expect(try outcome(Data(#"{"schema": 1, "cardsFile": {"cards": ["#.utf8)) == "damaged", "cut short")
        #expect(try outcome(Data(#"{"schema": 1}"#.utf8)) == "unsupported")
        #expect(try outcome(JSONCoding.encoder.encode(newer)) == "unsupported", "a newer schema would lose its fields")
        #expect(try outcome(JSONCoding.encoder.encode(AppData.fixture())) == "read")
    }

    /// Two damaged files set aside in the same second are both kept.
    @Test func keepsEveryDamagedFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DocumentStore(directory: dir)
        let now = Date(timeIntervalSince1970: 1_797_070_500)
        try Data("first".utf8).write(to: store.url)
        let first = try store.setAside(now: now)
        try Data("second".utf8).write(to: store.url)
        let second = try store.setAside(now: now)
        #expect(first.lastPathComponent == "best-card-picker.damaged-2026-12-12T101500.json")
        #expect(second.lastPathComponent == "best-card-picker.damaged-2026-12-12T101500-2.json")
        #expect(try String(contentsOf: first, encoding: .utf8) == "first")
        #expect(try String(contentsOf: second, encoding: .utf8) == "second")
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
        store.deleteKept()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    /// The widget never shows a card that was removed or turned off, and shows
    /// a renamed card by its new name.
    @Test func widgetAnswerFollowsTheCard() throws {
        var d = AppData.fixture()
        let answer = try #require(d.answer(for: .init(category: "restaurant"))?.lastAnswer(placeName: "Cafe", date: Date(timeIntervalSince1970: 0)))
        let id = try #require(answer.cardId)
        #expect(SharedSnapshot(appData: d, lastAnswer: answer).liveAnswer == answer)
        let i = try #require(d.cardsFile.cards.firstIndex { $0.id == id })
        d.cardsFile.cards[i].name = "Renamed"
        #expect(SharedSnapshot(appData: d, lastAnswer: answer).liveAnswer?.cardName == "Renamed")
        d.setEnabled(id, false)
        #expect(SharedSnapshot(appData: d, lastAnswer: answer).liveAnswer == nil)
        d.setEnabled(id, true)
        d.cardsFile.cards.remove(at: i)
        #expect(SharedSnapshot(appData: d, lastAnswer: answer).liveAnswer == nil)
        // A snapshot from before the catalog has no card id: not shown.
        var old = answer
        old.cardId = nil
        let decoded = try JSONCoding.decoder.decode(LastAnswer.self, from: JSONCoding.encoder.encode(old))
        #expect(decoded.cardId == nil)
        #expect(SharedSnapshot(appData: AppData.fixture(), lastAnswer: decoded).liveAnswer == nil)
    }

    @Test func noCardNumbersInStorage() throws {
        let json = String(data: try JSONCoding.encoder.encode(data), encoding: .utf8)!
        #expect(!CardsValidator.containsCardNumber(json))
    }

    /// Same table as "display text" in tests/shared.test.ts.
    @Test func categoriesInSentence() {
        let expected: [String: String] = [
            "restaurant": "restaurants and food delivery",
            "us_supermarket": "US supermarkets",
            "online_grocery": "online grocery",
            "whole_foods": "Whole Foods Market",
            "gas_ev": "gas and EV charging",
            "gas": "gas stations",
            "costco_gas": "Costco gas stations",
            "ev_charging": "EV charging",
            "streaming": "streaming",
            "drugstore": "drugstores",
            "us_online_retail": "US online retail",
            "amazon": "Amazon",
            "airline_united": "United Airlines",
            "airline_aa": "American Airlines",
            "airline_delta": "Delta Air Lines",
            "airline_southwest": "Southwest Airlines",
            "airline_alaska": "Alaska and Hawaiian Airlines",
            "airline_jetblue": "JetBlue",
            "airline_direct": "airlines (direct)",
            "hotel_marriott": "Marriott hotels",
            "hotel_hilton": "Hilton hotels",
            "hotel_hyatt": "Hyatt hotels",
            "hotel_ihg": "IHG hotels",
            "hotel_direct": "hotels (direct)",
            "chase_travel": "Chase Travel portal",
            "amex_travel_prepaid_hotel": "Amex Travel prepaid hotels",
            "aa_hotels_cars": "AAdvantage Hotels and Cars",
            "vacation_rental": "vacation rentals",
            "rideshare_transit": "rideshare, transit and parking",
            "rental_car": "rental cars",
            "wholesale_club": "wholesale clubs",
            "costco": "Costco",
            "apple": "Apple",
            "general": "everything else",
        ]
        #expect(Set(expected.keys) == Set(Categories.all))
        for category in Categories.all {
            #expect(Categories.inSentence(category) == expected[category])
        }
    }

    @Test func displayFormats() {
        #expect(Format.usd(50000) == "$50k")
        #expect(Format.usd(1500) == "$1,500")
        #expect(Format.usd(250) == "$250")
        #expect(Format.usd(1500.5) == "$1,500.5")
        #expect(Format.usd(999.9999) == "$1,000")
        // The catalog's label first, then the built-in table, then the key as words.
        #expect(Format.currency("cash") == "Cash back")
        #expect(Format.currency("chase_ur") == "Chase Ultimate Rewards points")
        #expect(Format.currency("delta_skymiles") == "Delta SkyMiles")
        #expect(Format.currency("chase_ur", catalog: nil) == "Chase Ultimate Rewards")
        #expect(Format.currency("amex_mr", catalog: nil) == "Amex Membership Rewards")
        #expect(Format.currency("united_miles", catalog: nil) == "United miles")
        #expect(Format.currency("aa_miles", catalog: nil) == "American AAdvantage miles")
        #expect(Format.currency("citi_ty") == "Citi ty")
        #expect(Format.usd(50_000_000) == "$50000k")
        // Every currency in the bundled rules has a name.
        for key in data.cardsFile.pointValuesCents.keys {
            #expect(Format.currencyNames[key] != nil, "\(key)")
        }
    }
}
