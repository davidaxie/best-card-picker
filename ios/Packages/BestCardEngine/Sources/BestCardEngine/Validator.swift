import Foundation

/// Checks an imported cards.json before the app accepts it.
public enum CardsValidator {
    public struct Problem: Error, Equatable, Sendable, CustomStringConvertible {
        public var message: String
        public var description: String { message }
    }

    public static let networks: Set<String> = ["amex", "visa", "mastercard", "discover"]

    /// An export from a build before the catalog carries the merchant entries
    /// every card file had then (one on "gas_ev", which no longer validates),
    /// so they are brought up to date before the checks, as the extension's
    /// importCardsJson does.
    public static func decode(_ data: Data) throws -> CardsFile {
        try rejectCardNumbers(data)
        let file: CardsFile
        do {
            file = try JSONDecoder().decode(CardsFile.self, from: data).migratingMerchants()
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

    /// What the card editor does with the last-digits field at Save.
    public enum LastDigitsInput: Equatable, Sendable {
        /// Blank: the card has no ending stored.
        case empty
        /// Exactly 4 or 5 ASCII digits, stored as typed.
        case digits(String)
        /// Nothing is stored and Save shows this message.
        case invalid(String)
    }

    public static let lastDigitsTooLong = "That's more than 5 digits. Enter only the last 4 or 5 digits, never the full card number."
    public static let lastDigitsBad = "Last digits must be 4 or 5 digits (0-9), or empty."
    /// Same words as NICKNAME_CARD_NUMBER in src/shared/state.ts.
    public static let nicknameCardNumber = "That looks like a card number. Use a nickname such as \"Gold\"; card numbers are never stored."

    /// Same rule as the extension's `checkLastDigitsInput` (src/shared/state.ts),
    /// checked input by input against ts_last_digits.json: spaces, tabs and line
    /// breaks at either end are ignored, then the rest must be 4 or 5 ASCII digits.
    /// Anything else is refused, so a pasted card number is never cut down to its
    /// first 5 digits and other scripts' digits never vanish silently.
    public static func checkLastDigitsInput(_ input: String) -> LastDigitsInput {
        let edge: Set<UInt32> = [0x20, 0x09, 0x0D, 0x0A]
        var scalars = Array(input.unicodeScalars)
        while let first = scalars.first, edge.contains(first.value) { scalars.removeFirst() }
        while let last = scalars.last, edge.contains(last.value) { scalars.removeLast() }
        let trimmed = String(String.UnicodeScalarView(scalars))
        if trimmed.isEmpty { return .empty }
        if isValidLastDigits(trimmed) { return .digits(trimmed) }
        let digitCount = scalars.filter { $0.value >= 0x30 && $0.value <= 0x39 }.count
        return .invalid(digitCount > 5 ? lastDigitsTooLong : lastDigitsBad)
    }

    /// A number typed into the card editor; "," counts as the decimal mark.
    /// nil for blank or unreadable text. The editor stores a blank required
    /// field as NaN so `validate` refuses it, rather than saving 0.
    public static func parseNumberInput(_ text: String) -> Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite else { return nil }
        return v
    }

    /// Card and catalog ids: same pattern as ID_RE in src/engine/validate.ts.
    public static func isValidId(_ s: String) -> Bool { matches(s, first: lowerDigit, rest: lowerDigit.union(["-"]), max: 41) }
    /// Cap groups, catalog option and choice ids: KEY_RE in src/engine/validate.ts.
    public static func isValidKey(_ s: String) -> Bool { matches(s, first: lowerDigit, rest: lowerDigit.union(["-", "_"]), max: 41) }

    private static let lowerDigit = Set("abcdefghijklmnopqrstuvwxyz0123456789".unicodeScalars)
    private static func matches(_ s: String, first: Set<Unicode.Scalar>, rest: Set<Unicode.Scalar>, max: Int) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard let head = scalars.first, scalars.count <= max, first.contains(head) else { return false }
        return scalars.dropFirst().allSatisfy { rest.contains($0) }
    }

    /// An empty card list is fine: a fresh install starts with no cards, and the
    /// last card can be removed.
    public static func validate(_ file: CardsFile) -> [Problem] {
        var out: [Problem] = []
        var seen = Set<String>()
        let known = Set(Categories.all)
        for card in file.cards {
            if card.id.isEmpty { out.append(Problem(message: "A card has no id.")) }
            else if !isValidId(card.id) { out.append(Problem(message: "\(card.name): the id \(card.id) must use lowercase letters, digits and dashes.")) }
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
                out += ruleProblems(rule, card: card.name)
            }
            out += capGroupProblems(card)
            out += catalogFieldProblems(card)
            if texts(card).contains(where: containsCardNumber) {
                out.append(Problem(message: "\(card.name): looks like a card number; card numbers are never stored."))
            }
        }
        if (Array(file.pointValuesCents.keys) + (file.merchants ?? []).flatMap { [$0.match, $0.name, $0.note].compactMap { $0 } }).contains(where: containsCardNumber) {
            out.append(Problem(message: "Point values or merchants: looks like a card number; card numbers are never stored."))
        }
        for m in file.merchants ?? [] where !known.contains(m.category) || Categories.isUmbrella(m.category) {
            let what = known.contains(m.category) ? "\(m.category) groups other categories; use one of them" : "unknown category \(m.category)"
            out.append(Problem(message: "Merchant \(m.match): \(what)."))
        }
        return out.map { Problem(message: redactCardNumbers($0.message)) }
    }

    /// Every piece of text on a card: nickname, badge, note, perk reasons, rule
    /// notes and so on. Privacy rule 1 checks each, as privacyScan does in
    /// src/engine/validate.ts.
    static func texts(_ card: Card) -> [String] {
        var out = [card.id, card.name, card.network, card.currency]
        out += [card.shortCode, card.color, card.note, card.last4, card.catalogId].compactMap { $0 }
        out += card.verify ?? []
        out += (card.preferredFor ?? []).flatMap { [$0.category, $0.reason] }
        out += card.rules.flatMap { r in [r.category, r.capGroup, r.from, r.until, r.note].compactMap { $0 } }
        for (option, choices) in card.catalogChoices ?? [:] { out += [option] + choices }
        return out
    }

    /// The checks on a rule's newer fields (same rules as checkRule in src/engine/validate.ts).
    static func ruleProblems(_ rule: Rule, card name: String) -> [Problem] {
        var out: [Problem] = []
        let label = Categories.label(rule.category)
        if let cap = rule.capUsdPerYear, !(cap > 0) { out.append(Problem(message: "\(name) \(label): the cap must be more than 0.")) }
        if (rule.capPeriod != nil || rule.capGroup != nil), rule.capUsdPerYear == nil {
            out.append(Problem(message: "\(name) \(label): a cap period or group needs a cap amount."))
        }
        if let group = rule.capGroup, !isValidKey(group) {
            out.append(Problem(message: "\(name) \(label): cap group \(group) must use lowercase letters, digits, - and _."))
        }
        for (key, value) in [("from", rule.from), ("until", rule.until)] {
            if let value, !Engine.isValidDate(value) { out.append(Problem(message: "\(name) \(label): \(key) must be a real YYYY-MM-DD date.")) }
        }
        if let from = rule.from, let until = rule.until, Engine.isValidDate(from), Engine.isValidDate(until), until < from {
            out.append(Problem(message: "\(name) \(label): until is before from."))
        }
        return out
    }

    /// Rules in one cap group share one cap, so they must agree on it.
    static func capGroupProblems(_ card: Card) -> [Problem] {
        var seen: [String: Rule] = [:]
        var out: [Problem] = []
        for rule in card.rules {
            guard let group = rule.capGroup else { continue }
            if let first = seen[group] {
                if first.capUsdPerYear != rule.capUsdPerYear || (first.capPeriod ?? .year) != (rule.capPeriod ?? .year) {
                    out.append(Problem(message: "\(card.name): cap group \(group) has different caps."))
                }
            } else {
                seen[group] = rule
            }
        }
        return out
    }

    static func catalogFieldProblems(_ card: Card) -> [Problem] {
        var out: [Problem] = []
        if let id = card.catalogId, !isValidId(id) { out.append(Problem(message: "\(card.name): catalog id \(id) is not valid.")) }
        if let revision = card.catalogRevision, revision < 1 { out.append(Problem(message: "\(card.name): catalog revision must be 1 or more.")) }
        for (option, choices) in card.catalogChoices ?? [:] where !isValidKey(option) || !choices.allSatisfy(isValidKey) {
            out.append(Problem(message: "\(card.name): catalog choice \(option) is not valid."))
        }
        if card.catalogId == nil, card.catalogRevision != nil || card.catalogEdited != nil || card.catalogChoices != nil {
            out.append(Problem(message: "\(card.name): catalog fields need a catalog id."))
        }
        return out
    }

    /// Privacy rule 1: never accept anything that looks like a card number
    /// (a run of 12 or more digits, allowing spaces or dashes between groups;
    /// real YYYY-MM-DD dates are left out, see containsCardNumber).
    public static func rejectCardNumbers(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { return }
        if containsCardNumber(text) {
            throw Problem(message: "The file contains something that looks like a card number. Card numbers are never stored.")
        }
    }

    /// Masks every run `containsCardNumber` flags. Messages quote the input,
    /// so a pasted number never reaches the screen or a log (same idea as
    /// redactCardNumbers in src/engine/validate.ts).
    public static func redactCardNumbers(_ text: String) -> String {
        let chars = Array(text), inDate = dateMask(chars)
        var out = "", run = "", gap = "", digits = 0
        func flush() {
            out += digits >= 12 ? "[card number removed]" : run
            out += gap
            run = ""; gap = ""; digits = 0
        }
        for (i, ch) in chars.enumerated() {
            if isDigit(ch) && !inDate[i] {
                run += gap; gap = ""; run.append(ch); digits += 1
            } else if (ch == " " || ch == "-") && !inDate[i] && !run.isEmpty {
                gap.append(ch)
            } else {
                flush(); out.append(ch)
            }
        }
        flush()
        return out
    }

    /// Twelve or more digits with only spaces and dashes between them, real
    /// YYYY-MM-DD dates left out, so "2026-10-01 - 2026-12-31" in a note is
    /// two dates. Same rule as looksLikeCardNumber in src/engine/validate.ts.
    public static func containsCardNumber(_ text: String) -> Bool {
        let chars = Array(text), inDate = dateMask(chars)
        var digits = 0
        for (i, ch) in chars.enumerated() {
            if inDate[i] { digits = 0 }
            else if isDigit(ch) { digits += 1; if digits >= 12 { return true } }
            else if ch == " " || ch == "-" { continue }
            else { digits = 0 }
        }
        return false
    }

    static func isDigit(_ ch: Character) -> Bool { ch.isASCII && ch.isNumber }

    /// Marks each real YYYY-MM-DD date that touches no other digit, scanning
    /// left to right like ISO_DATE_ALL in src/engine/validate.ts. A 4-4-4-4 or
    /// 4-6-5 card number never holds one.
    static func dateMask(_ chars: [Character]) -> [Bool] {
        var mask = Array(repeating: false, count: chars.count)
        var i = 0
        while i + 10 <= chars.count {
            if isDate(chars, at: i) {
                for j in i..<(i + 10) { mask[j] = true }
                i += 10
            } else {
                i += 1
            }
        }
        return mask
    }

    static func isDate(_ c: [Character], at i: Int) -> Bool {
        if i > 0, isDigit(c[i - 1]) { return false }
        if i + 10 < c.count, isDigit(c[i + 10]) { return false }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for k in range {
                guard isDigit(c[i + k]), let d = c[i + k].wholeNumberValue else { return nil }
                value = value * 10 + d
            }
            return value
        }
        guard c[i + 4] == "-", c[i + 7] == "-", let year = number(0..<4), let month = number(5..<7), let day = number(8..<10) else { return false }
        return (1900...2099).contains(year) && (1...12).contains(month) && (1...31).contains(day)
    }
}
