import Foundation
import Testing
@testable import BestCardEngine

/// data/catalog_tests.json (copied by ios/scripts/sync-shared-data.sh): earn
/// rates checked by hand against the issuer terms. tests/catalog-data.test.ts
/// runs the same cases on the TypeScript engine.
struct HandCheckedFile: Decodable, Sendable {
    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        var id: String
        var catalogId: String
        var choices: [String: [String]]?
        var input: PurchaseContext
        var capReached: [String]?
        var rate: Double
        var basis: Basis?
        var why: String
        var testDescription: String { id }
    }
    var cases: [Case]

    static let shared: HandCheckedFile = {
        let url = Bundle.module.url(forResource: "catalog_tests", withExtension: "json")!
        return try! JSONDecoder().decode(HandCheckedFile.self, from: Data(contentsOf: url))
    }()
}

@Suite("Hand-checked catalog rates (catalog_tests.json)")
struct CatalogDataTests {
    let catalog = CatalogFile.bundled!

    @Test func everyCatalogCardHasCases() {
        #expect(Set(HandCheckedFile.shared.cases.map(\.catalogId)) == Set(catalog.cards.map(\.catalogId)))
    }

    @Test("each card earns the issuer's rate", arguments: HandCheckedFile.shared.cases)
    func rate(_ c: HandCheckedFile.Case) {
        let empty = CardsFile(version: 1, updated: catalog.updated, pointValuesCents: [:], cards: [])
        let added = Catalog.add(catalog.entry(c.catalogId)!, to: empty, catalog: catalog, saved: c.choices)
        let categories = Set(c.capReached ?? [])
        let keys = added.card.rules.filter { $0.capUsdPerYear != nil && categories.contains($0.category) }.map(Caps.key)
        let reached = Dictionary(keys.map { ($0, CapEntry(reached: true)) }, uniquingKeysWith: { a, _ in a })
        let options = EngineOptions(capState: reached.isEmpty ? nil : [added.card.id: reached])
        let r = Engine(file: added.file).recommend(c.input, options: options)
        #expect(r.cardId == added.card.id, "\(c.why)")
        #expect(r.rate == c.rate, "\(c.why)")
        if let basis = c.basis { #expect(r.basis == basis, "\(c.why)") }
    }
}
