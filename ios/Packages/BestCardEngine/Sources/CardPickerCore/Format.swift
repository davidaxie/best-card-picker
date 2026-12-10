import Foundation
import BestCardEngine

/// Display text for numbers and keys that the rules file stores raw.
/// Same output as fmtUsd and currencyLabel in src/shared/view.ts.
public enum Format {
    /// 50000 -> "$50k", 1500 -> "$1,500", 1500.5 -> "$1,500.5".
    public static func usd(_ amount: Double) -> String {
        if amount >= 1000, amount.truncatingRemainder(dividingBy: 1000) == 0 {
            return "$" + String(format: "%.0f", amount / 1000) + "k"   // whole thousands, ungrouped like fmtUsd
        }
        return "$" + number(amount)
    }

    /// Like JavaScript's toLocaleString('en-US'): grouped, at most 3 decimals.
    private static func number(_ value: Double) -> String {
        value.formatted(.number
            .precision(.fractionLength(0...3))
            .rounded(rule: .toNearestOrAwayFromZero)
            .locale(Locale(identifier: "en_US")))
    }

    static let currencyNames: [String: String] = [
        "cash": "Cash back",
        "chase_ur": "Chase Ultimate Rewards",
        "amex_mr": "Amex Membership Rewards",
        "united_miles": "United miles",
        "aa_miles": "American AAdvantage miles",
    ]

    /// Cents with one decimal, halves rounded up: 1.25 -> "1.3", 8 -> "8.0".
    /// Same as centsText in src/shared/view.ts (printf alone rounds ties to even).
    public static func cents(_ x: Double) -> String {
        String(format: "%.1f", (x * 10 + 0.5).rounded(.down) / 10)
    }

    /// "a", "a and b", "a, b, and c" (English, as the app is).
    public static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", and " + items[items.count - 1]
        }
    }

    /// A cap switch in words. Title: its categories, after the card's badge
    /// code (else its name) when `withCard`; detail: "$1,500 a quarter at 5%,
    /// shared". Same text as capSwitchText in src/shared/view.ts.
    public static func capSwitch(_ sw: CapSwitch, card: Card?, withCard: Bool) -> (title: String, detail: String) {
        let categories = list(sw.categories.map(Categories.inSentence))
        let title = withCard
            ? (card?.shortCode ?? card?.name ?? sw.cardId) + " " + categories
            : categories.prefix(1).uppercased() + categories.dropFirst()
        var rates: [Double] = []
        for r in sw.rules where !rates.contains(r.rate) { rates.append(r.rate) }
        let currency = card?.currency ?? "cash"
        let rateText = rates.sorted(by: >).map { Engine.formatRate($0, currency: currency) }.joined(separator: " and ")
        let period = ["year": "a year", "quarter": "a quarter", "month": "a month"][sw.period.rawValue] ?? ""
        return (title, "\(usd(sw.capUsd)) \(period) at \(rateText)" + (sw.categories.count > 1 ? ", shared" : ""))
    }

    /// The "would be your pick" line (PRD 6.3). `picks` are categories;
    /// `othersOn`: another card is on; `held`: the card is in My cards; `on`: and turned on.
    public static func pickText(_ picks: [String], othersOn: Bool, held: Bool, on: Bool) -> String {
        if !othersOn { return "It would be your pick for everything until you add more cards." }
        if picks.isEmpty { return held ? "It isn't your pick for anything right now." : "It wouldn't change any of your picks." }
        let names = list(picks.map(Categories.label))
        return held && on ? "Your pick for: \(names)" : "With your cards, this would be your pick for: \(names)"
    }

    /// "amex_mr" -> "Amex Membership Rewards points": the catalog's label,
    /// else this table, else the key as words ("citi_ty" -> "Citi ty").
    public static func currency(_ key: String, catalog: CatalogFile? = CatalogFile.bundled) -> String {
        if let label = catalog?.currencies[key]?.label { return label }
        if let name = currencyNames[key] { return name }
        let words = key.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
