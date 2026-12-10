import Foundation

/// "Cap reached" switches: a Swift port of src/engine/caps.ts. One switch per
/// capGroup (and per ungrouped capped category); it writes every category it
/// covers, and quarterly and monthly switches clear when the period rolls over.
public struct CapSwitch: Equatable, Sendable, Identifiable {
    public var cardId: String
    /// The capGroup, else the category of an ungrouped capped rule.
    public var key: String
    /// Every category the switch writes.
    public var categories: [String]
    /// The rules it covers, in card order.
    public var rules: [Rule]
    public var capUsd: Double
    public var period: CapPeriod
    var grouped: Bool

    public var id: String { "\(cardId)|\(grouped ? "g" : "c")|\(key)" }
}

public enum Caps {
    /// One switch per capGroup and per ungrouped capped category, in card order.
    public static func switches(_ card: Card) -> [CapSwitch] {
        var out: [CapSwitch] = []
        for rule in card.rules {
            guard let cap = rule.capUsdPerYear else { continue }
            let key = rule.capGroup ?? rule.category
            let grouped = rule.capGroup != nil
            if let i = out.firstIndex(where: { $0.key == key && $0.grouped == grouped }) {
                out[i].rules.append(rule)
                if !out[i].categories.contains(rule.category) { out[i].categories.append(rule.category) }
            } else {
                out.append(CapSwitch(cardId: card.id, key: key, categories: [rule.category], rules: [rule], capUsd: cap,
                                     period: rule.capPeriod ?? .year, grouped: grouped))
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
        guard let entry = capState[sw.cardId]?[sw.categories[0]] else { return false }
        return entry.reached == true || (entry.usedUsd.map { $0 >= sw.capUsd } ?? false)
    }

    public enum Spent: Equatable, Sendable {
        case unchanged
        case clear
        case amount(Double)
    }

    /// Set a switch: the same entry goes to every category it covers, stamped
    /// with the current quarter or month.
    public static func set(_ capState: CapState, _ sw: CapSwitch, reached: Bool? = nil, spent: Spent = .unchanged, date: String) -> CapState {
        var next = capState
        var forCard = next[sw.cardId] ?? [:]
        var entry = forCard[sw.categories[0]] ?? CapEntry()
        if let reached { entry.reached = reached }
        switch spent {
        case .unchanged: break
        case .clear: entry.usedUsd = nil
        case .amount(let used): entry.usedUsd = used
        }
        entry.period = periodKey(sw.period, date: date)
        for c in sw.categories { forCard[c] = entry }
        next[sw.cardId] = forCard
        return next
    }

    /// On launch: clear quarterly and monthly switches set in an earlier period
    /// (or with none recorded). Yearly switches stay.
    public static func roll(_ capState: CapState, cards: [Card], date: String) -> CapState {
        var next = capState
        for card in cards {
            for sw in switches(card) {
                guard let key = periodKey(sw.period, date: date) else { continue }
                for c in sw.categories {
                    guard let entry = next[card.id]?[c], entry.period != key else { continue }
                    next[card.id]?[c] = nil
                    if next[card.id]?.isEmpty == true { next[card.id] = nil }
                }
            }
        }
        return next
    }
}
