import Foundation
import MapKit
import Testing
import BestCardEngine
@testable import CardPickerCore

@Suite("Bundled brand list (brands.json)")
struct BrandIndexTests {
    let brands = BrandIndex.shared
    let engine = AppData.fixture().engine

    @Test func loadsThousandsOfBrands() {
        #expect(brands.count > 3000)
    }

    @Test func everyEntryIsValid() {
        let merchants = BrandIndex.loadBundled()
        let known = Set(Categories.all)
        let unknown = merchants.filter { !known.contains($0.category) }.map(\.match)
        #expect(unknown.isEmpty, "unknown categories: \(unknown.prefix(5))")
        // Keys must be exactly what the engine's normalize produces.
        let off = merchants.filter { Engine.normalize($0.match) != $0.match }.map(\.match)
        #expect(off.isEmpty, "not normalized: \(off.prefix(5))")
        // Walmart and Target are never supermarkets, under any store name.
        let wt = merchants.filter { $0.match.split(separator: " ").contains { $0 == "walmart" || $0 == "target" } }
        #expect(wt.allSatisfy { $0.category == "general" })
    }

    @Test func walmartAndTargetAreNeverSupermarkets() {
        for name in ["Walmart Neighborhood Market", "Walmart Supercenter", "Super Target", "Target"] {
            let r = PlaceCategoryMapper.resolve(name: name, poi: .foodMarket, rememberedCategory: nil, engine: engine)
            #expect(r.category == "general", "\(name) -> \(r.category)")
        }
    }

    @Test func wholeNameOnly() {
        #expect(brands.lookup("McDonald's")?.category == "restaurant")
        #expect(brands.lookup("Circle K")?.category == "gas")
        #expect(brands.lookup("Circle K 2741")?.category == "gas")      // store number
        #expect(brands.lookup("Home Depot")?.category == "general")        // stored as "The Home Depot"
        #expect(brands.lookup("Kings")?.category == "us_supermarket")
        #expect(brands.lookup("Kings BBQ") == nil)                           // no prefix match
        // An NSI alias takes its brand's main category, unless it names fuel.
        #expect(brands.lookup("Tops Friendly Markets")?.category == "us_supermarket")
        #expect(brands.lookup("Tops Gas")?.category == "gas")
    }

    @Test func resolverOrder() {
        // A bundled brand beats the MapKit guess...
        let k = PlaceCategoryMapper.resolve(name: "Circle K", poi: .store, rememberedCategory: nil, engine: engine)
        #expect(k.category == "gas" && k.source == .brand)
        // ...but an unknown name falls through to MapKit.
        let bbq = PlaceCategoryMapper.resolve(name: "Kings BBQ", poi: .restaurant, rememberedCategory: nil, engine: engine)
        #expect(bbq.category == "restaurant" && bbq.source == .mapKit)
        // Curated merchants.json still wins over the bundled list.
        let tj = PlaceCategoryMapper.resolve(name: "Trader Joe's", poi: nil, rememberedCategory: nil, engine: engine)
        #expect(tj.category == "us_supermarket" && tj.source == .brand)
    }

    @Test func searchRanksCuratedAndPrefixFirst() {
        let tj = brands.search("trader")
        #expect(tj.first?.name == "Trader Joe's" && tj.first?.curated == true)
        let mc = brands.search("mcdon")
        #expect(mc.first?.name == "McDonald's" && mc.first?.category == "restaurant")
        #expect(brands.search("chevr").first?.category == "gas")
        // "Mac's" is an NSI alias of Circle K (general); search lists Circle K once.
        #expect(brands.search("circle k").filter { $0.name == "Circle K" }.map(\.category) == ["gas"])
        #expect(brands.search("electrify").first?.category == "ev_charging")
        #expect(brands.search("hampton inn").first?.category == "hotel_hilton")
        #expect(brands.search("x").isEmpty)                  // too short
        #expect(brands.search("cafe rio").contains { $0.category == "restaurant" })
    }

    @Test func curatedNameIsListedOnceWithItsReviewedCategory() {
        // brands.json also has "Costco gas" as plain gas.
        #expect(brands.search("costco").map(\.name) == ["Costco", "Costco Gas"])
        #expect(brands.search("costco gas").map(\.category) == ["costco_gas"])
        for m in DefaultData.curatedBrands() {
            let key = BrandIndex.fold(m.name ?? m.match.capitalized)
            let same = brands.search(key, limit: 100).filter { BrandIndex.fold($0.name) == key }
            #expect(same.allSatisfy { $0.curated }, "\(key): \(same.map(\.category))")
        }
    }

    /// BSD-3-Clause asks for the copyright notice, the conditions and the
    /// disclaimer in what ships with the app; Settings > About shows this text.
    @Test func bundlesTheStoreListLicense() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CardPickerCore/Resources/brands-LICENSE.md")
        let file = try String(contentsOf: source, encoding: .utf8)
        #expect(BrandIndex.licenseText == file)   // the whole file, not a summary
        #expect(BrandIndex.licenseText.contains("name-suggestion-index contributors"))
        #expect(BrandIndex.licenseText.contains("Redistributions in binary form must reproduce the above copyright notice"))
        #expect(BrandIndex.licenseText.contains("PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS \"AS IS\""))
    }

    @Test func searchAnswerUsesTheHitCategory() throws {
        let data = AppData.fixture()
        let hit = try #require(brands.search("safeway").first)
        let answer = try #require(data.answer(for: PurchaseContext(category: hit.category, merchant: hit.name, channel: .inStore)))
        #expect(answer.card.id == data.cardsFile.cards.first { $0.shortCode == "GOLD" }?.id)
    }
}
