import Foundation

/// "Cap reached" switches: a Swift port of src/engine/caps.ts. Scoring reads
/// capState[cardId][capKey(rule)]: rules in a capGroup share one entry, keyed
/// "group:<name>", and an ungrouped capped rule uses its category. One switch
/// per key; quarterly and monthly switches clear when the period rolls over,
/// and switches stay when a card's rules are replaced.
public struct CapSwitch: Equatable, Sendable, Identifiable {
    public var cardId: String
    /// The capState key: "group:<capGroup>", else the category of an ungrouped capped rule.
    public var key: String
    /// The categories of the rules it covers (for the switch's label).
    public var categories: [String]
    /// The rules it covers, in card order.
    public var rules: [Rule]
    public var capUsd: Double
    public var period: CapPeriod

    public var id: String { "\(cardId)|\(key)" }
}

public enum Caps {
    /// Where a capped rule's switch is stored. Two rotating quarters that share
    /// a category have separate groups, so they never share an entry.
    public static func key(_ rule: Rule) -> String {
        rule.capGroup.map { "group:\($0)" } ?? rule.category
    }

    /// One switch per capGroup and per ungrouped capped category, in card
    /// order. With a date, only rules that apply on it count, so an ended
    /// quarter's switch goes away and next quarter's waits.
    public static func switches(_ card: Card, date: String? = nil) -> [CapSwitch] {
        var out: [CapSwitch] = []
        for rule in card.rules {
            guard let cap = rule.capUsdPerYear else { continue }
            if let date, !Engine.ruleActive(rule, date: date) { continue }
            let key = key(rule)
            if let i = out.firstIndex(where: { $0.key == key }) {
                out[i].rules.append(rule)
                if !out[i].categories.contains(rule.category) { out[i].categories.append(rule.category) }
            } else {
                out.append(CapSwitch(cardId: card.id, key: key, categories: [rule.category], rules: [rule], capUsd: cap,
                                     period: rule.capPeriod ?? .year))
            }
        }
        return out
    }

    /// "2026-Q4" or "2026-12" for quarterly and monthly caps; nil for yearly ones.
    public static func periodKey(_ period: CapPeriod, date: String) -> String? {
        let year = date.prefix(4)
        let monthText = date.dropFirst(5).prefix(2)
        guard let month = Int(monthText) else { return nil }
        switch period {
        case .quarter: return "\(year)-Q\((month - 1) / 3 + 1)"
        case .month: return "\(year)-\(monthText)"
        case .year: return nil
        }
    }

    /// Marked reached, or the amount spent reached the cap (the engine's test).
    public static func isOn(_ capState: CapState, _ sw: CapSwitch) -> Bool {
        guard let entry = capState[sw.cardId]?[sw.key] else { return false }
        return entry.reached == true || (entry.usedUsd.map { $0 >= sw.capUsd } ?? false)
    }

    public enum Spent: Equatable, Sendable {
        case unchanged
        case clear
        case amount(Double)
    }

    /// Set a switch, stamped with the current quarter or month so it clears
    /// when the period ends.
    public static func set(_ capState: CapState, _ sw: CapSwitch, reached: Bool? = nil, spent: Spent = .unchanged, date: String) -> CapState {
        var next = capState
        var entry = next[sw.cardId]?[sw.key] ?? CapEntry()
        if let reached { entry.reached = reached }
        switch spent {
        case .unchanged: break
        case .clear: entry.usedUsd = nil
        case .amount(let used): entry.usedUsd = used
        }
        entry.period = periodKey(sw.period, date: date)
        next[sw.cardId, default: [:]][sw.key] = entry
        return next
    }

    /// On launch: clear quarterly and monthly switches set in an earlier period
    /// (or with none recorded). Yearly switches stay.
    public static func roll(_ capState: CapState, cards: [Card], date: String) -> CapState {
        var next = capState
        for card in cards {
            for sw in switches(card) {
                guard let key = periodKey(sw.period, date: date),
                      let entry = next[card.id]?[sw.key], entry.period != key else { continue }
                next[card.id]?[sw.key] = nil
                if next[card.id]?.isEmpty == true { next[card.id] = nil }
            }
        }
        return next
    }

    private static func related(_ a: CapSwitch, _ b: CapSwitch) -> Bool {
        a.categories.contains { x in
            b.categories.contains { y in Categories.chain(x).contains(y) || Categories.chain(y).contains(x) }
        }
    }

    /// After a card's rules are replaced (Review, Update, Reset, an editor
    /// save): keep its cap switches (PRD 6.8). A new switch keeps its own
    /// entry, else takes the entry of an old switch that covered the same
    /// category, a parent or a child (the old "gas_ev" cap becomes the "gas"
    /// one). Entries no rule uses any more are dropped.
    public static func carry(_ capState: CapState, before: Card, after: Card) -> CapState {
        guard let old = capState[before.id] else { return capState }
        let oldSwitches = switches(before).filter { old[$0.key] != nil }
        var kept: [String: CapEntry] = [:]
        for sw in switches(after) where kept[sw.key] == nil {
            let from = old[sw.key] != nil ? sw.key : oldSwitches.first { related($0, sw) }?.key
            if let from, let entry = old[from] { kept[sw.key] = entry }
        }
        if before.id == after.id && kept == old { return capState }
        var next = capState
        next[before.id] = nil
        if !kept.isEmpty { next[after.id] = kept }
        return next
    }
}
