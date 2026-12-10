import Foundation
import BestCardEngine

/// The device's local date as YYYY-MM-DD: the engine's `date` input and the
/// catalog's "today" (PRD 11, step B).
public enum Today {
    /// YYYY-MM-DD in the Gregorian calendar, whatever calendar the phone is
    /// set to (Japanese, Buddhist): rule dates are Gregorian. Only the time
    /// zone of `calendar` is used.
    public static func string(_ date: Date = Date(), calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
}

/// What Undo puts back after Remove: the card at its old place, its cap
/// switches and its Review flag (PRD 6.6).
public struct RemovedCards: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var card: Card
        public var index: Int
        public var caps: [String: CapEntry]?
        public var pendingReview: Bool
    }
    public var items: [Item]

    public init(items: [Item] = []) { self.items = items }
}

/// What Undo takes back after Add.
public struct AddedCard: Equatable, Sendable {
    public var card: Card
    /// Point values Add filled in from the catalog; Undo removes them again
    /// unless another card uses that currency.
    public var addedCurrencies: [String]
}

extension AppData {
    /// Answers need at least one card that is on. With none, every answer
    /// surface says "Add your cards" instead of "no card accepted" (PRD 6.10).
    public var hasEnabledCards: Bool { cardsFile.cards.contains(where: \.isEnabled) }

    public static let addCardsMessage = "Add your cards to get answers."
    /// Same words as ALL_CARDS_OFF_MESSAGE in src/shared/view.ts.
    public static let allCardsOffMessage = "All your cards are turned off. Turn one on to get answers."

    /// What to say with no card on: add one, or turn one on.
    public var noCardsMessage: String { cardsFile.cards.isEmpty ? Self.addCardsMessage : Self.allCardsOffMessage }
    /// The same, short enough for the inline lock screen widget.
    public var noCardsShortText: String { cardsFile.cards.isEmpty ? "Add your cards" : "Turn a card on" }

    // MARK: Migration

    /// On launch and after an import: link cards to the catalog (PRD 7.6)
    /// and move remembered "gas and EV charging" place choices to gas, now
    /// that the two are separate categories (Q14). Returns true if anything changed.
    @discardableResult
    public mutating func migrate(catalog: CatalogFile?) -> Bool {
        let before = self
        if let catalog {
            let result = Catalog.link(cardsFile, catalog: catalog)
            cardsFile = result.file
            for link in result.linked where link.differs { markForReview(link.cardId) }
        }
        placeCategories = placeCategories.mapValues(Self.purchaseCategory)
        savedPlaces = savedPlaces.map { place in
            var p = place
            p.category = Self.purchaseCategory(place.category)
            return p
        }
        return self != before
    }

    /// A stored place category as a purchase category: the old umbrella
    /// "gas_ev" becomes "gas".
    public static func purchaseCategory(_ category: String) -> String {
        category == "gas_ev" ? "gas" : category
    }

    public func needsReview(_ cardId: String) -> Bool { pendingReview?.contains(cardId) == true }

    mutating func markForReview(_ cardId: String) {
        guard !needsReview(cardId) else { return }
        pendingReview = (pendingReview ?? []) + [cardId]
    }

    mutating func clearReview(_ cardId: String) {
        let rest = (pendingReview ?? []).filter { $0 != cardId }
        pendingReview = rest.isEmpty ? nil : rest
    }

    // MARK: Add, remove, Undo

    /// Add a catalog card at the end (PRD 6.4). Missing point values come from
    /// the catalog default; an existing value is never overwritten.
    public mutating func add(_ entry: CatalogEntry, choices: [String: [String]]?, catalog: CatalogFile, today: String) -> AddedCard {
        let result = Catalog.add(entry, to: cardsFile, catalog: catalog, saved: choices, today: today)
        cardsFile = result.file
        return AddedCard(card: result.card, addedCurrencies: result.addedCurrencies)
    }

    public mutating func undoAdd(_ added: AddedCard) {
        guard let i = cardsFile.cards.firstIndex(where: { $0.id == added.card.id }) else { return }
        cardsFile.cards.remove(at: i)
        capState[added.card.id] = nil
        clearReview(added.card.id)
        for c in added.addedCurrencies where !cardsFile.cards.contains(where: { $0.currency == c }) {
            cardsFile.pointValuesCents[c] = nil
        }
    }

    /// Remove cards now, keeping what Undo needs. Point values stay.
    public mutating func removeCards(_ ids: [String]) -> RemovedCards {
        var items: [RemovedCards.Item] = []
        for (i, card) in cardsFile.cards.enumerated() where ids.contains(card.id) {
            items.append(.init(card: card, index: i, caps: capState[card.id], pendingReview: needsReview(card.id)))
        }
        let gone = Set(items.map(\.card.id))
        cardsFile.cards.removeAll { gone.contains($0.id) }
        for id in gone {
            capState[id] = nil
            clearReview(id)
        }
        return RemovedCards(items: items)
    }

    public mutating func removeCard(_ id: String) -> RemovedCards { removeCards([id]) }

    public mutating func removeAllCards() -> RemovedCards { removeCards(cardsFile.cards.map(\.id)) }

    /// Undo for Remove: each card back at its old position with its cap
    /// switches. A card added since with the same id keeps it; the restored
    /// card gets the next free id instead.
    public mutating func restore(_ removed: RemovedCards) {
        for item in removed.items.sorted(by: { $0.index < $1.index }) {
            var card = item.card
            if self.card(card.id) != nil { card.id = Catalog.uniqueCardId(card.id, taken: cardsFile.cards.map(\.id)) }
            cardsFile.cards.insert(card, at: min(item.index, cardsFile.cards.count))
            if let caps = item.caps { capState[card.id] = caps }
            if item.pendingReview { markForReview(card.id) }
        }
    }

    public mutating func setEnabled(_ id: String, _ on: Bool) {
        guard let i = cardsFile.cards.firstIndex(where: { $0.id == id }) else { return }
        cardsFile.cards[i].enabled = on ? nil : false
    }

    // MARK: Edit, update, review

    /// Save from the card editor: a catalog card whose earn fields changed is
    /// marked "Edited by you" (PRD 6.7). A currency without a point value gets
    /// the catalog default.
    public mutating func save(_ card: Card, catalog: CatalogFile?) {
        if let i = cardsFile.cards.firstIndex(where: { $0.id == card.id }) {
            capState = Caps.carry(capState, before: cardsFile.cards[i], after: card)
            cardsFile.cards[i] = Catalog.markEdited(before: cardsFile.cards[i], after: card)
        } else {
            cardsFile.cards.append(card)
        }
        fillPointValue(card.currency, catalog: catalog)
    }

    mutating func fillPointValue(_ currency: String, catalog: CatalogFile?) {
        guard cardsFile.pointValuesCents[currency] == nil else { return }
        cardsFile.pointValuesCents[currency] = catalog?.currencies[currency]?.defaultCents ?? 1
    }

    /// Update card, Reset to catalog rules, or Use catalog rules after Review:
    /// the catalog's earn fields with the saved (or given) answers; nickname,
    /// badge, colour, last digits, on/off and cap switches stay.
    public mutating func applyCatalog(to cardId: String, catalog: CatalogFile, choices: [String: [String]]? = nil) {
        guard let i = cardsFile.cards.firstIndex(where: { $0.id == cardId }),
              let entry = catalog.entry(cardsFile.cards[i].catalogId) else { return }
        let card = Catalog.apply(entry, to: cardsFile.cards[i], saved: choices)
        capState = Caps.carry(capState, before: cardsFile.cards[i], after: card)
        cardsFile.cards[i] = card
        fillPointValue(card.currency, catalog: catalog)
        clearReview(cardId)
    }

    /// Keep mine: no prompt until the catalog's next revision.
    public mutating func keepMine(_ cardId: String, catalog: CatalogFile) {
        guard let i = cardsFile.cards.firstIndex(where: { $0.id == cardId }),
              let entry = catalog.entry(cardsFile.cards[i].catalogId) else { return }
        cardsFile.cards[i] = Catalog.keepMine(cardsFile.cards[i], entry: entry)
        clearReview(cardId)
    }

    /// Turn a rotating quarter's 5% rules on or off.
    public mutating func setQuarter(_ quarterId: String, active: Bool, cardId: String, catalog: CatalogFile) {
        guard let i = cardsFile.cards.firstIndex(where: { $0.id == cardId }),
              let entry = catalog.entry(cardsFile.cards[i].catalogId) else { return }
        cardsFile.cards[i] = Catalog.setQuarter(quarterId, active: active, card: cardsFile.cards[i], entry: entry)
    }

    /// Cards whose catalog entry has a newer revision.
    public func cardsWithUpdates(_ catalog: CatalogFile) -> [Card] {
        cardsFile.cards.filter { Catalog.hasUpdate($0, catalog: catalog) }
    }

    // MARK: Cap switches

    /// Switches whose rules apply today: an ended quarter's goes away.
    public func capSwitches(today: String) -> [CapSwitch] { cardsFile.cards.flatMap { Caps.switches($0, date: today) } }

    public mutating func setCapSwitch(_ sw: CapSwitch, reached: Bool, today: String) {
        capState = Caps.set(capState, sw, reached: reached, date: today)
    }

    /// On launch: clear quarterly and monthly switches from an earlier period.
    public mutating func rollCaps(today: String) {
        capState = Caps.roll(capState, cards: cardsFile.cards, date: today)
    }
}
