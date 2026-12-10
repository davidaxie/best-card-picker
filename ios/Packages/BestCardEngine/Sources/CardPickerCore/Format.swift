import Foundation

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

    /// "amex_mr" -> "Amex Membership Rewards". An unknown key reads as words:
    /// "citi_ty" -> "Citi ty".
    public static func currency(_ key: String) -> String {
        if let name = currencyNames[key] { return name }
        let words = key.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
