import Foundation

/// Checks an imported cards.json before the app accepts it.
public enum CardsValidator {
    public struct Problem: Error, Equatable, Sendable, CustomStringConvertible {
        public var message: String
        public var description: String { message }
    }

    public static let networks: Set<String> = ["amex", "visa", "mastercard", "discover"]

    public static func decode(_ data: Data) throws -> CardsFile {
        try rejectCardNumbers(data)
        let file: CardsFile
        do {
            file = try JSONDecoder().decode(CardsFile.self, from: data)
        } catch {
            throw Problem(message: "Not a cards.json file: \(error.localizedDescription)")
        }
        let problems = validate(file)
        if let first = problems.first { throw first }
        return file
    }

    /// True for exactly 4 or 5 ASCII digits, the same test as the extension's
    /// `/^\d{4,5}$/`. Checked byte by byte: comparing Characters would let a
    /// digit carrying a combining mark or variation selector (e.g. "1234\u{FE0F}")
    /// through, because such a Character still sorts between "0" and "9".
    public static func isValidLastDigits(_ s: String) -> Bool {
        (4...5).contains(s.utf8.count) && s.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// What the card editor stores from a typed or pasted value: the ASCII
    /// digits only, at most 5 (Amex shows a 5-digit ending), or nil when none
    /// are left. Marks and selectors attached to a digit are dropped, not kept.
    public static func cleanLastDigits(_ input: String) -> String? {
        var out = String.UnicodeScalarView()
        for scalar in input.unicodeScalars where scalar.value >= 0x30 && scalar.value <= 0x39 {
            out.append(scalar)
            if out.count == 5 { break }
        }
        return out.isEmpty ? nil : String(out)
    }

    /// A number typed into the card editor; "," counts as the decimal mark.
    /// nil for blank or unreadable text. The editor stores a blank required
    /// field as NaN so `validate` refuses it, rather than saving 0.
    public static func parseNumberInput(_ text: String) -> Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite else { return nil }
        return v
    }

    public static func validate(_ file: CardsFile) -> [Problem] {
        var out: [Problem] = []
        if file.cards.isEmpty { out.append(Problem(message: "The file has no cards.")) }
        var seen = Set<String>()
        let known = Set(Categories.all)
        for card in file.cards {
            if card.id.isEmpty { out.append(Problem(message: "A card has no id.")) }
            if !seen.insert(card.id).inserted { out.append(Problem(message: "Duplicate card id \(card.id).")) }
            if !networks.contains(card.network.lowercased()) {
                out.append(Problem(message: "\(card.name): unknown network \(card.network)."))
            }
            if file.pointValuesCents[card.currency] == nil {
                out.append(Problem(message: "\(card.name): no point value for \(card.currency)."))
            }
            // Same messages as the extension's blankNumberErrors (src/shared/view.ts).
            if !card.baseRate.isFinite { out.append(Problem(message: "\(card.name): enter a base rate.")) }
            if !card.foreignFeePct.isFinite { out.append(Problem(message: "\(card.name): enter a foreign fee, 0 if none.")) }
            if card.baseRate < 0 || card.foreignFeePct < 0 {
                out.append(Problem(message: "\(card.name): rates and fees cannot be negative."))
            }
            // 4 or 5 digits: Amex shows a 5-digit ending (SCHEMA_CHANGES.md, 2026-11-19).
            if let last = card.last4, !isValidLastDigits(last) {
                out.append(Problem(message: "\(card.name): last4 must be 4 or 5 digits."))
            }
            for perk in card.preferredFor ?? [] where !known.contains(perk.category) {
                out.append(Problem(message: "\(card.name): unknown perk category \(perk.category)."))
            }
            for rule in card.rules {
                if !known.contains(rule.category) {
                    out.append(Problem(message: "\(card.name): unknown category \(rule.category)."))
                }
                if rule.rate < 0 { out.append(Problem(message: "\(card.name): negative rate.")) }
            }
        }
        for m in file.merchants ?? [] where !known.contains(m.category) {
            out.append(Problem(message: "Merchant \(m.match): unknown category \(m.category)."))
        }
        return out
    }

    /// Privacy rule 1: never accept anything that looks like a card number
    /// (a run of 12 or more digits, allowing spaces or dashes between groups).
    public static func rejectCardNumbers(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { return }
        if containsCardNumber(text) {
            throw Problem(message: "The file contains something that looks like a card number. Card numbers are never stored.")
        }
    }

    public static func containsCardNumber(_ text: String) -> Bool {
        var digits = 0
        for ch in text {
            if ch.isASCII && ch.isNumber { digits += 1; if digits >= 12 { return true } }
            else if ch == " " || ch == "-" { continue }
            else { digits = 0 }
        }
        return false
    }
}
