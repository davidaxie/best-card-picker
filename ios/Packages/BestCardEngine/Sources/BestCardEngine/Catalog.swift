import Foundation

// The card catalog (data/catalog.json): a Swift port of src/engine/catalog.ts.
// Turning an entry into a card, adding it, update and review, search and the
// preview's text all give the same output as the TypeScript version; the
// CatalogParityTests suite checks them against ts_catalog.json. Scoring never
// reads the catalog: a card added from it is an ordinary cards.json card.

// MARK: - File format

public struct CatalogCurrency: Codable, Equatable, Sendable {
    public var label: String
    /// Default point value in cents; never overwrites a value the user has.
    public var defaultCents: Double
    public var note: String?
    /// No issuer cash value: the default is a placeholder and the app asks.
    public var estimate: Bool?
    /// Point values that depend on a bank relationship tier (BofA Rewards).
    /// The new-currency prompt offers these; the first is the default.
    public var tiers: [CatalogTier]?
}

public struct CatalogTier: Codable, Equatable, Sendable {
    public var label: String
    public var cents: Double
}

public enum CatalogStatus: String, Codable, Sendable {
    case open
    case closedToNew = "closed_to_new"
    case discontinued
}

public enum CatalogKind: String, Codable, Sendable, CaseIterable {
    case cash, travel, airline, hotel
}

/// A catalog entry's card: a cards.json card without id and personal fields.
public struct CatalogCard: Codable, Equatable, Sendable {
    public var name: String
    public var shortCode: String?
    public var color: String?
    public var network: String
    public var currency: String
    public var foreignFeePct: Double
    public var baseRate: Double
    public var rules: [Rule]
    public var preferredFor: [PerkPreference]?
    public var note: String?
}

public struct CatalogChoice: Codable, Equatable, Sendable {
    public struct Set: Codable, Equatable, Sendable {
        public var network: String?
        public var baseRate: Double?
        public var currency: String?
    }
    public var id: String
    public var label: String
    public var addRules: [Rule]?
    public var set: Set?
    public var addPreferredFor: [PerkPreference]?
    /// A bonus this choice gives that the app can't score.
    public var unscored: String?
}

public struct CatalogOption: Codable, Equatable, Sendable {
    public var id: String
    public var question: String
    /// How many choices to pick.
    public var pick: Int
    /// The preselected choice ids; exactly `pick` of them.
    public var `default`: [String]
    public var choices: [CatalogChoice]
}

/// A published rotating-bonus quarter. Activating it adds its rules, dated.
public struct CatalogQuarter: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var from: String
    public var until: String
    public var text: String
    public var rules: [Rule]
    public var activateBy: String?
}

public struct CatalogUnscored: Codable, Equatable, Sendable {
    public var text: String
    public var from: String?
    public var until: String?
}

public struct CatalogEntry: Codable, Equatable, Sendable, Identifiable {
    public struct Source: Codable, Equatable, Sendable {
        public var url: String
        public var checkedOn: String
        public var kind: String
    }
    public struct Art: Codable, Equatable, Sendable {
        public var color: String
        public var color2: String
        public var text: String
    }
    public struct FeeChange: Codable, Equatable, Sendable {
        public var from: String
        public var annualFeeUsd: Double
    }

    public var catalogId: String
    public var revision: Int
    public var status: CatalogStatus
    public var issuer: String
    public var kind: CatalogKind
    public var aliases: [String]?
    public var annualFeeUsd: Double
    public var feeChange: FeeChange?
    public var perks: [String]?
    public var unscored: [CatalogUnscored]?
    public var source: Source
    public var art: Art
    public var card: CatalogCard
    public var options: [CatalogOption]?
    public var quarters: [CatalogQuarter]?
    /// Card fields not confirmed on an issuer source; copied into the card.
    public var verify: [String]?
    public var replacedBy: String?
    public var replacedOn: String?
    public var replaces: [String]?

    public var id: String { catalogId }
}

public struct CatalogFile: Codable, Equatable, Sendable {
    public var version: Int
    public var updated: String
    public var currencies: [String: CatalogCurrency]
    /// Extra search words per issuer: "American Express" -> ["Amex"].
    public var issuerAliases: [String: [String]]?
    public var cards: [CatalogEntry]

    public init(version: Int = 1, updated: String = "", currencies: [String: CatalogCurrency] = [:], issuerAliases: [String: [String]]? = nil, cards: [CatalogEntry] = []) {
        self.version = version
        self.updated = updated
        self.currencies = currencies
        self.issuerAliases = issuerAliases
        self.cards = cards
    }

    public func entry(_ catalogId: String?) -> CatalogEntry? {
        guard let catalogId else { return nil }
        return cards.first { $0.catalogId == catalogId }
    }

    /// The entry a stored card id links to: its own id or one in `replaces`.
    public func entry(forCardId id: String) -> CatalogEntry? {
        cards.first { $0.catalogId == id || $0.replaces?.contains(id) == true }
    }

    /// The bundled data/catalog.json.
    public static let bundled: CatalogFile? = {
        guard let url = BundledData.catalogURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CatalogFile.self, from: data)
    }()
}

// MARK: - Validation

/// Checks data/catalog.json (same rules as validateCatalogFile in
/// src/engine/catalog.ts, which also refuses unknown fields).
public enum CatalogValidator {
    public static let maxCombinations = 1000

    public static func decode(_ data: Data) throws -> CatalogFile {
        try CardsValidator.rejectCardNumbers(data)
        let file: CatalogFile
        do {
            file = try JSONDecoder().decode(CatalogFile.self, from: data)
        } catch {
            throw CardsValidator.Problem(message: "Not a catalog file: \(error.localizedDescription)")
        }
        if let first = validate(file).first { throw first }
        return file
    }

    public static func validate(_ file: CatalogFile) -> [CardsValidator.Problem] {
        var out: [String] = []
        if file.version != 1 { out.append("version: must be 1") }
        if !Engine.isValidDate(file.updated) { out.append("updated: must be a real YYYY-MM-DD date") }
        if file.currencies.isEmpty { out.append("currencies: at least one") }
        for (key, value) in file.currencies.sorted(by: { $0.key < $1.key }) {
            if !(0...100).contains(value.defaultCents) || key.isEmpty { out.append("currencies.\(key): default from 0 to 100 cents") }
            if let tiers = value.tiers {
                if tiers.count < 2 { out.append("currencies.\(key).tiers: at least two tiers") }
                if tiers.contains(where: { !(0...100).contains($0.cents) || $0.label.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    out.append("currencies.\(key).tiers: label and 0 to 100 cents")
                }
                if tiers.first?.cents != value.defaultCents { out.append("currencies.\(key).tiers: the first tier must equal defaultCents") }
            }
        }
        if file.cards.isEmpty { out.append("cards: at least one") }
        var ids = Set<String>()
        var links: [String: String] = [:]
        let known = Set(Categories.all)
        for entry in file.cards {
            let p = entry.catalogId
            if !CardsValidator.isValidId(p) { out.append("\(p): catalogId must use lowercase letters, digits and dashes") }
            if !ids.insert(p).inserted { out.append("\(p): duplicate catalogId") }
            for link in [p] + (entry.replaces ?? []) {
                if let owner = links[link], owner != p { out.append("\(p): id \(link) also links to \(owner)") }
                links[link] = p
            }
            if entry.revision < 1 { out.append("\(p): revision must be 1 or more") }
            if entry.annualFeeUsd < 0 { out.append("\(p): annual fee from 0") }
            if !entry.source.url.hasPrefix("https://") { out.append("\(p): source.url must be https") }
            if !Engine.isValidDate(entry.source.checkedOn) { out.append("\(p): source.checkedOn must be a date") }
            if file.currencies[entry.card.currency] == nil { out.append("\(p): currency \(entry.card.currency) not in currencies") }
            if let change = entry.feeChange, !Engine.isValidDate(change.from) { out.append("\(p): feeChange.from must be a date") }
            if entry.replacedBy != nil || entry.replacedOn != nil, entry.status != .discontinued {
                out.append("\(p): only a discontinued card has replacedBy or replacedOn")
            }
            for u in entry.unscored ?? [] {
                for d in [u.from, u.until].compactMap({ $0 }) where !Engine.isValidDate(d) { out.append("\(p): unscored date \(d)") }
                if let f = u.from, let t = u.until, t < f { out.append("\(p): unscored until is before from") }
            }
            var optionIds = Set<String>()
            for option in entry.options ?? [] {
                let choiceIds = option.choices.map(\.id)
                if !CardsValidator.isValidKey(option.id) || option.id == Catalog.quartersKey { out.append("\(p): option id \(option.id)") }
                if !optionIds.insert(option.id).inserted { out.append("\(p): duplicate option \(option.id)") }
                if Set(choiceIds).count != choiceIds.count || choiceIds.count < 2 { out.append("\(p).\(option.id): choices") }
                if option.pick < 1 || option.pick >= choiceIds.count { out.append("\(p).\(option.id): pick") }
                if option.default.count != option.pick || Set(option.default).count != option.default.count
                    || !option.default.allSatisfy(choiceIds.contains) {
                    out.append("\(p).\(option.id): default")
                }
                for choice in option.choices {
                    if !CardsValidator.isValidKey(choice.id) { out.append("\(p).\(option.id): choice id \(choice.id)") }
                    if let c = choice.set?.currency, file.currencies[c] == nil { out.append("\(p).\(option.id): currency \(c)") }
                    if let n = choice.set?.network, !CardsValidator.networks.contains(n) { out.append("\(p).\(option.id): network \(n)") }
                    for perk in choice.addPreferredFor ?? [] where !known.contains(perk.category) { out.append("\(p): perk \(perk.category)") }
                }
            }
            var quarterIds = Set<String>()
            for q in entry.quarters ?? [] {
                if !CardsValidator.isValidKey(q.id) || !quarterIds.insert(q.id).inserted { out.append("\(p): quarter id \(q.id)") }
                if !Engine.isValidDate(q.from) || !Engine.isValidDate(q.until) || q.until < q.from { out.append("\(p).\(q.id): dates") }
                if let by = q.activateBy, !Engine.isValidDate(by) { out.append("\(p).\(q.id): activateBy") }
                if q.rules.isEmpty { out.append("\(p).\(q.id): at least one rule") }
                if q.rules.contains(where: { $0.from != nil || $0.until != nil }) { out.append("\(p).\(q.id): quarter rules take the quarter's dates") }
            }
            let combos = Catalog.choiceCombinations(entry)
            if combos.count > maxCombinations { out.append("\(p): more than \(maxCombinations) combinations"); continue }
            let values = file.currencies.mapValues(\.defaultCents)
            for choices in combos {
                let card = Catalog.instantiate(entry, saved: choices).withId(p)
                let problems = CardsValidator.validate(CardsFile(version: 1, updated: file.updated, pointValuesCents: values, cards: [card]))
                if let first = problems.first { out.append("\(p) with \(choices): \(first.message)"); break }
            }
        }
        for entry in file.cards {
            if let to = entry.replacedBy, !ids.contains(to) { out.append("\(entry.catalogId).replacedBy: no entry \(to)") }
        }
        // The text itself is left out of the message: it may be the number.
        if Catalog.allStrings(file).contains(where: CardsValidator.containsCardNumber) {
            out.append("catalog.json: something looks like a card number; card numbers are never stored")
        }
        return out.map { CardsValidator.Problem(message: CardsValidator.redactCardNumbers($0)) }
    }
}

// MARK: - Catalog functions

extension Card {
    /// A card with the same fields and another id.
    public func withId(_ id: String) -> Card {
        var copy = self
        copy.id = id
        return copy
    }
}

/// The functions in src/engine/catalog.ts, same names and output.
public enum Catalog {
    /// catalogChoices key for activated rotating quarters.
    public static let quartersKey = "quarters"
    /// PRD 9.1: checked more than 120 days before today.
    public static let staleAfterDays = 120

    // MARK: Instantiation

    /// Each saved answer that still fits its option, else the default; choice ids
    /// in the option's order. `invalid` lists options whose saved answer didn't fit.
    public static func resolveChoices(_ entry: CatalogEntry, saved: [String: [String]]?) -> (choices: [String: [String]], invalid: [String]) {
        var choices: [String: [String]] = [:]
        var invalid: [String] = []
        for option in entry.options ?? [] {
            let ids = option.choices.map(\.id)
            let want = saved?[option.id]
            let fits = want.map { $0.count == option.pick && Swift.Set($0).count == $0.count && $0.allSatisfy(ids.contains) } ?? false
            if want != nil && !fits { invalid.append(option.id) }
            let picked = fits ? want! : option.default
            choices[option.id] = ids.filter(picked.contains)
        }
        let quarters = (entry.quarters ?? []).map(\.id).filter { saved?[quartersKey]?.contains($0) == true }
        if !quarters.isEmpty { choices[quartersKey] = quarters }
        return (choices, invalid)
    }

    /// A catalog entry plus answers -> a card with an empty id. Order: the entry's
    /// rules, each option's choices in catalog order, then activated quarters.
    public static func instantiate(_ entry: CatalogEntry, saved: [String: [String]]? = nil) -> Card {
        let choices = resolveChoices(entry, saved: saved).choices
        let c = entry.card
        var card = Card(id: "", name: c.name, shortCode: c.shortCode, color: c.color, network: c.network, currency: c.currency,
                        foreignFeePct: c.foreignFeePct, baseRate: c.baseRate, rules: c.rules, preferredFor: c.preferredFor, note: c.note)
        for option in entry.options ?? [] {
            for choice in option.choices where choices[option.id]?.contains(choice.id) == true {
                if let n = choice.set?.network { card.network = n }
                if let r = choice.set?.baseRate { card.baseRate = r }
                if let cur = choice.set?.currency { card.currency = cur }
                card.rules += choice.addRules ?? []
                if let perks = choice.addPreferredFor { card.preferredFor = (card.preferredFor ?? []) + perks }
            }
        }
        for q in entry.quarters ?? [] where choices[quartersKey]?.contains(q.id) == true {
            card.rules += q.rules.map { dated($0, q) }
        }
        if let verify = entry.verify, !verify.isEmpty { card.verify = verify }
        card.catalogId = entry.catalogId
        card.catalogRevision = entry.revision
        if !choices.isEmpty { card.catalogChoices = choices }
        return card
    }

    static func dated(_ rule: Rule, _ q: CatalogQuarter) -> Rule {
        var r = rule
        r.from = q.from
        r.until = q.until
        return r
    }

    static func subsets(_ xs: [String], _ k: Int) -> [[String]] {
        if k == 0 { return [[]] }
        guard xs.count >= k, let head = xs.first else { return [] }
        let rest = Array(xs.dropFirst())
        return subsets(rest, k - 1).map { [head] + $0 } + subsets(rest, k)
    }

    /// Every answer set: all picks of every option, times no quarters, each
    /// quarter alone and (with two or more) all quarters.
    public static func choiceCombinations(_ entry: CatalogEntry) -> [[String: [String]]] {
        var combos: [[String: [String]]] = [[:]]
        for option in entry.options ?? [] {
            let picks = subsets(option.choices.map(\.id), option.pick)
            combos = combos.flatMap { c in picks.map { pick in c.merging([option.id: pick]) { _, b in b } } }
        }
        let q = (entry.quarters ?? []).map(\.id)
        let quarterSets: [[String]] = [[]] + q.map { [$0] } + (q.count > 1 ? [q] : [])
        return combos.flatMap { c in quarterSets.map { qs in qs.isEmpty ? c : c.merging([quartersKey: qs]) { _, b in b } } }
    }

    // MARK: Adding, editing, updating

    /// catalogId, then catalogId-2, -3, ... trimmed to stay within 41 characters.
    public static func uniqueCardId(_ base: String, taken: some Sequence<String>) -> String {
        let used = Swift.Set(taken)
        if !used.contains(base) { return base }
        var n = 2
        while true {
            let suffix = "-\(n)"
            var stem = String(base.prefix(41 - suffix.count))
            while stem.hasSuffix("-") { stem.removeLast() }
            let id = stem + suffix
            if !used.contains(id) { return id }
            n += 1
        }
    }

    public struct AddResult: Equatable, Sendable {
        public var file: CardsFile
        public var card: Card
        /// Currencies that were missing and now use the catalog default.
        public var addedCurrencies: [String]
    }

    /// Add a catalog card at the end. Missing point values come from the
    /// catalog default; an existing value is never overwritten.
    public static func add(_ entry: CatalogEntry, to file: CardsFile, catalog: CatalogFile, saved: [String: [String]]? = nil, today: String? = nil) -> AddResult {
        let id = uniqueCardId(entry.catalogId, taken: file.cards.map(\.id))
        let card = instantiate(entry, saved: saved).withId(id)
        var next = file
        var added: [String] = []
        if next.pointValuesCents[card.currency] == nil {
            next.pointValuesCents[card.currency] = catalog.currencies[card.currency]?.defaultCents ?? 1
            added.append(card.currency)
        }
        next.cards.append(card)
        if let today { next.updated = today }
        return AddResult(file: next, card: card, addedCurrencies: added)
    }

    /// The fields of a rule that change a pick, numbers at full precision (as
    /// ruleKey in src/engine/catalog.ts): a rate of 3.00001 is not 3.
    static func ruleKey(_ r: Rule) -> String {
        [r.category, "\(r.rate)", r.capUsdPerYear.map { "\($0)" } ?? "-", (r.capPeriod ?? .year).rawValue,
         r.capGroup ?? "-", r.usOnly == true ? "us" : "-", r.from ?? "-", r.until ?? "-"].joined(separator: "|")
    }

    /// The fields that change a pick. Notes, verify flags and perk reasons don't count.
    public static func earnKey(_ card: Card) -> String {
        let rules = card.rules.map(ruleKey).sorted().joined(separator: ";")
        let perks = (card.preferredFor ?? []).map(\.category).sorted().joined(separator: ",")
        return [card.network, card.currency, "\(card.foreignFeePct)", "\(card.baseRate)", rules, perks].joined(separator: "#")
    }

    public static func earnFieldsEqual(_ a: Card, _ b: Card) -> Bool { earnKey(a) == earnKey(b) }

    /// After an editor save: a catalog card whose earn fields changed is marked edited.
    public static func markEdited(before: Card, after: Card) -> Card {
        guard after.catalogId != nil, after.catalogEdited != true, !earnFieldsEqual(before, after) else { return after }
        var out = after
        out.catalogEdited = true
        return out
    }

    public static func hasUpdate(_ card: Card, catalog: CatalogFile) -> Bool {
        guard let entry = catalog.entry(card.catalogId) else { return false }
        return (card.catalogRevision ?? 0) < entry.revision
    }

    /// Update card / Reset to catalog rules. Keeps id, nickname, badge, colour,
    /// last digits and on/off as they are.
    public static func apply(_ entry: CatalogEntry, to card: Card, saved: [String: [String]]? = nil) -> Card {
        var out = instantiate(entry, saved: saved ?? card.catalogChoices).withId(card.id)
        out.name = card.name
        out.shortCode = card.shortCode
        out.color = card.color
        out.enabled = card.enabled
        out.last4 = card.last4
        return out
    }

    /// Keep mine: stop asking until the next revision.
    public static func keepMine(_ card: Card, entry: CatalogEntry) -> Card {
        var out = card
        out.catalogRevision = entry.revision
        out.catalogEdited = true
        return out
    }

    public struct Link: Equatable, Sendable {
        public var cardId: String
        public var catalogId: String
        /// The card's rules don't match the catalog: show Review.
        public var differs: Bool
    }

    /// Migration: link cards without a catalogId whose id is a catalog id or
    /// listed in `replaces`. A matching card links silently; otherwise it is
    /// marked edited and the caller offers Review.
    public static func link(_ file: CardsFile, catalog: CatalogFile) -> (file: CardsFile, linked: [Link]) {
        var linked: [Link] = []
        var next = file
        next.cards = file.cards.map { card in
            guard card.catalogId == nil, let entry = catalog.entry(forCardId: card.id) else { return card }
            let fresh = instantiate(entry)
            let differs = !earnFieldsEqual(card, fresh)
            var out = card
            out.catalogId = entry.catalogId
            out.catalogRevision = entry.revision
            if let choices = fresh.catalogChoices { out.catalogChoices = choices }
            if differs { out.catalogEdited = true }
            linked.append(Link(cardId: card.id, catalogId: entry.catalogId, differs: differs))
            return out
        }
        return (next, linked)
    }

    /// Activate or clear a rotating quarter: its dated rules are added or
    /// removed. Clearing takes off every rule dated exactly to the quarter, so a
    /// rule from an older revision or one the user edited goes too.
    public static func setQuarter(_ quarterId: String, active on: Bool, card: Card, entry: CatalogEntry) -> Card {
        guard let quarter = entry.quarters?.first(where: { $0.id == quarterId }) else { return card }
        var active = Swift.Set(card.catalogChoices?[quartersKey] ?? [])
        if active.contains(quarterId) == on { return card }
        let datedRules = quarter.rules.map { dated($0, quarter) }
        var out = card
        out.rules = on ? card.rules + datedRules : card.rules.filter { $0.from != quarter.from || $0.until != quarter.until }
        if on { active.insert(quarterId) } else { active.remove(quarterId) }
        let order = (entry.quarters ?? []).map(\.id).filter(active.contains)
        var choices = card.catalogChoices ?? [:]
        choices[quartersKey] = order.isEmpty ? nil : order
        out.catalogChoices = choices.isEmpty ? nil : choices
        return out
    }

    /// Current and upcoming quarters on this date.
    public static func currentQuarters(_ entry: CatalogEntry, date: String) -> [CatalogQuarter] {
        (entry.quarters ?? []).filter { $0.until >= date }
    }

    // MARK: Text

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "2027-01-24" -> "Jan 24, 2027".
    public static func dateText(_ date: String) -> String {
        let parts = date.split(separator: "-").map(String.init)
        guard parts.count == 3, let m = Int(parts[1]), (1...12).contains(m), let d = Int(parts[2]) else { return date }
        return "\(months[m - 1]) \(d), \(parts[0])"
    }

    /// 50000 -> "$50,000"; 1500.5 -> "$1,500.50".
    public static func usdText(_ amount: Double) -> String {
        let cents = Int((amount * 100).rounded())
        let whole = cents / 100
        var digits = Array(String(whole))
        var grouped = ""
        while digits.count > 3 {
            grouped = "," + String(digits.suffix(3)) + grouped
            digits.removeLast(3)
        }
        grouped = String(digits) + grouped
        let rest = cents % 100
        return rest == 0 ? "$\(grouped)" : "$\(grouped).\(rest < 10 ? "0" : "")\(rest)"
    }

    public static func networkName(_ network: String) -> String {
        ["visa": "Visa", "mastercard": "Mastercard", "amex": "American Express", "discover": "Discover"][network] ?? network
    }

    // MARK: Card facts

    /// "No annual fee" or "$95 a year".
    public static func feeText(_ entry: CatalogEntry) -> String {
        entry.annualFeeUsd == 0 ? "No annual fee" : "\(usdText(entry.annualFeeUsd)) a year"
    }

    /// "No longer offered to new applicants", "Became <card> on <date>", or nil for an open card.
    public static func statusText(_ entry: CatalogEntry, catalog: CatalogFile) -> String? {
        switch entry.status {
        case .open: return nil
        case .closedToNew: return "No longer offered to new applicants"
        case .discontinued:
            let next = catalog.entry(entry.replacedBy)?.card.name
            let when = entry.replacedOn.map { " on \(dateText($0))" } ?? ""
            return next.map { "Became \($0)\(when)" } ?? "Discontinued\(when)"
        }
    }

    /// "Chase · Visa · $795 a year · No foreign fee". An announced fee change still ahead is added in brackets.
    public static func factsLine(card: Card, entry: CatalogEntry?, today: String) -> String {
        let issuer = entry?.issuer ?? "Custom card"
        let network = networkName(card.network)
        var parts = network == issuer ? [issuer] : [issuer, network] // not "American Express · American Express"
        if let entry {
            var fee = feeText(entry)
            if let change = entry.feeChange, change.from > today {
                fee += " (\(usdText(change.annualFeeUsd)) from \(dateText(change.from)))"
            }
            parts.append(fee)
        }
        parts.append(card.foreignFeePct == 0 ? "No foreign fee" : "\(Engine.formatNumber(card.foreignFeePct))% foreign fee")
        return parts.joined(separator: " · ")
    }

    static let verifyFieldNames = ["foreignFeePct": "foreign fee", "network": "network", "annualFeeUsd": "annual fee",
                                   "baseRate": "base rate", "rules": "bonus rates", "currency": "rewards currency"]

    /// "Not confirmed with the issuer: foreign fee, network." for an entry's verify list, or nil.
    public static func unconfirmedText(_ fields: [String]?) -> String? {
        guard let fields, !fields.isEmpty else { return nil }
        return "Not confirmed with the issuer: " + fields.map { verifyFieldNames[$0] ?? $0 }.joined(separator: ", ") + "."
    }

    /// "chase.com" from "https://creditcards.chase.com/...": the last two labels of the host.
    public static func siteName(_ url: String) -> String {
        guard let host = URL(string: url)?.host, !host.isEmpty else { return url }
        return host.split(separator: ".").suffix(2).joined(separator: ".")
    }

    /// The entry Add adds: a discontinued card's replacement when the catalog
    /// has it (PRD 6.2: Aviator Red shows "Became ..." with that card's Add), else the entry itself.
    public static func addTarget(_ entry: CatalogEntry, catalog: CatalogFile) -> CatalogEntry {
        guard entry.status == .discontinued, let next = catalog.entry(entry.replacedBy) else { return entry }
        return next
    }

    /// "Ranks first on United flights: free checked bag": a perk preference in words.
    public static func perkText(_ perk: PerkPreference) -> String {
        "Ranks first \(Categories.phrase(perk.category)): \(perk.reason)"
    }

    /// The alias a search matched when the card's own name and issuer don't,
    /// so "aviator" explains why Citi / AAdvantage Platinum Select is listed.
    public static func aliasMatch(_ entry: CatalogEntry, query: String) -> String? {
        let q = searchWords(query)
        guard !q.isEmpty else { return nil }
        func matches(_ text: String) -> Bool {
            let words = searchWords(text)
            return q.allSatisfy { w in words.contains { $0.hasPrefix(w) } }
        }
        if matches(entry.card.name + " " + entry.issuer) { return nil }
        return entry.aliases?.first(where: matches)
    }

    /// Where the rules came from and when they were checked (PRD 6.3).
    public static func sourceText(_ entry: CatalogEntry) -> String {
        let others = entry.source.kind == "issuer" ? "" : " and other sources"
        return "Rules from \(siteName(entry.source.url))\(others), checked \(dateText(entry.source.checkedOn)). Card terms change; your card agreement wins."
    }

    /// "first $1,500 each quarter, shared"; nil without a cap.
    public static func capText(_ rule: Rule, card: Card) -> String? {
        guard let cap = rule.capUsdPerYear else { return nil }
        let amount = usdText(cap)
        let period = rule.capPeriod ?? .year
        let text = period == .year ? "up to \(amount) a year" : "first \(amount) each \(period.rawValue)"
        let shared = rule.capGroup.map { g in card.rules.filter { $0.capGroup == g }.count > 1 } ?? false
        return shared ? "\(text), shared" : text
    }

    /// "from Jan 24, 2027", "until Dec 31, 2026", "Jan 1, 2027 to Mar 31, 2027".
    public static func datesText(from: String?, until: String?) -> String? {
        switch (from, until) {
        case let (f?, u?): return "\(dateText(f)) to \(dateText(u))"
        case let (f?, nil): return "from \(dateText(f))"
        case let (nil, u?): return "until \(dateText(u))"
        default: return nil
        }
    }

    public struct EarnLine: Codable, Equatable, Sendable {
        /// nil for the base rate ("Everything else").
        public var category: String?
        public var rate: Double
        public var rateText: String
        public var label: String
        public var centsPerDollar: Double
        public var detail: String?
        public var note: String?
        public var verify: Bool
    }

    /// The card's earn lines, highest rate first, ending with "Everything else".
    /// Rules that ended before `date` are left out.
    public static func earnLines(_ card: Card, pointValueCents: Double, date: String) -> [EarnLine] {
        var lines = card.rules.filter { $0.until == nil || $0.until! >= date }.map { r in
            let detail = [capText(r, card: card), datesText(from: r.from, until: r.until), r.usOnly == true ? "US purchases only" : nil].compactMap { $0 }
            return EarnLine(category: r.category, rate: r.rate, rateText: Engine.formatRate(r.rate, currency: card.currency),
                            label: Categories.label(r.category), centsPerDollar: Engine.round4(r.rate * pointValueCents),
                            detail: detail.isEmpty ? nil : detail.joined(separator: " · "), note: r.note, verify: r.verify == true)
        }
        // Stable, like Array.prototype.sort in the extension.
        lines = lines.enumerated().sorted { a, b in a.element.rate != b.element.rate ? a.element.rate > b.element.rate : a.offset < b.offset }.map(\.element)
        lines.append(EarnLine(category: nil, rate: card.baseRate, rateText: Engine.formatRate(card.baseRate, currency: card.currency),
                              label: "Everything else", centsPerDollar: Engine.round4(card.baseRate * pointValueCents),
                              detail: nil, note: nil, verify: false))
        return lines
    }

    /// "4x at restaurants · 4x at US supermarkets", or the base rate alone.
    public static func earnSummary(_ card: Card, date: String) -> String {
        var best: [(String, Double)] = []
        for r in card.rules where Engine.ruleActive(r, date: date) && r.rate > card.baseRate {
            if let i = best.firstIndex(where: { $0.0 == r.category }) { best[i].1 = max(best[i].1, r.rate) }
            else { best.append((r.category, r.rate)) }
        }
        let top = best.enumerated().sorted { a, b in a.element.1 != b.element.1 ? a.element.1 > b.element.1 : a.offset < b.offset }.prefix(2).map(\.element)
        if top.isEmpty { return "\(Engine.formatRate(card.baseRate, currency: card.currency)) on everything" }
        return top.map { "\(Engine.formatRate($0.1, currency: card.currency)) \(Categories.phrase($0.0))" }.joined(separator: " · ")
    }

    static func ruleSummary(_ r: Rule, card: Card) -> String {
        ["\(Engine.formatRate(r.rate, currency: card.currency)) \(Categories.phrase(r.category))", capText(r, card: card),
         datesText(from: r.from, until: r.until), r.usOnly == true ? "US purchases only" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    /// Each rule with its slot (category and dates) and its position among rules in that slot.
    static func slotted(_ rules: [Rule]) -> (order: [(Rule, String, Int)], bySlot: [String: [Rule]]) {
        var bySlot: [String: [Rule]] = [:]
        var order: [(Rule, String, Int)] = []
        for r in rules {
            let key = [r.category, r.from ?? "-", r.until ?? "-"].joined(separator: "|")
            order.append((r, key, bySlot[key]?.count ?? 0))
            bySlot[key, default: []].append(r)
        }
        return (order, bySlot)
    }

    /// What Update (or Review) would change, in words, from the user's card to
    /// the catalog's. Empty when they earn the same.
    public static func changeLines(mine: Card, theirs: Card, catalog: CatalogFile, entry: CatalogEntry? = nil, date: String? = nil) -> [String] {
        var out: [String] = []
        func currency(_ c: String) -> String { catalog.currencies[c]?.label ?? c }
        if let change = entry?.feeChange, let entry, date.map({ change.from >= $0 }) ?? true {
            out.append("Annual fee: \(usdText(entry.annualFeeUsd)) → \(usdText(change.annualFeeUsd)) from \(dateText(change.from))")
        }
        if mine.network != theirs.network { out.append("Network: \(networkName(mine.network)) → \(networkName(theirs.network))") }
        if mine.currency != theirs.currency { out.append("Rewards: \(currency(mine.currency)) → \(currency(theirs.currency))") }
        if mine.foreignFeePct != theirs.foreignFeePct {
            func fee(_ x: Double) -> String { x == 0 ? "none" : "\(Engine.formatNumber(x))%" }
            out.append("Foreign fee: \(fee(mine.foreignFeePct)) → \(fee(theirs.foreignFeePct))")
        }
        if mine.baseRate != theirs.baseRate {
            out.append("Everything else: \(Engine.formatRate(mine.baseRate, currency: mine.currency)) → \(Engine.formatRate(theirs.baseRate, currency: theirs.currency))")
        }
        // Rules pair up by category and dates; two rules in the same slot pair in order.
        let mineSlots = slotted(mine.rules), theirsSlots = slotted(theirs.rules)
        for (r, key, i) in mineSlots.order {
            if let list = theirsSlots.bySlot[key], i < list.count {
                let t = list[i]
                if ruleKey(r) != ruleKey(t) { out.append("\(Categories.label(r.category)): \(ruleSummary(r, card: mine)) → \(ruleSummary(t, card: theirs))") }
            } else {
                out.append("Drops \(ruleSummary(r, card: mine))")
            }
        }
        for (t, key, i) in theirsSlots.order where i >= (mineSlots.bySlot[key]?.count ?? 0) {
            out.append("Adds \(ruleSummary(t, card: theirs))")
        }
        let mineFirst = Swift.Set((mine.preferredFor ?? []).map(\.category))
        let theirsFirst = Swift.Set((theirs.preferredFor ?? []).map(\.category))
        for p in mine.preferredFor ?? [] where !theirsFirst.contains(p.category) { out.append("No longer ranks first \(Categories.phrase(p.category))") }
        for p in theirs.preferredFor ?? [] where !mineFirst.contains(p.category) { out.append("Ranks first \(Categories.phrase(p.category)): \(p.reason)") }
        return out
    }

    /// The not-counted items still worth showing on this date.
    public static func unscoredLines(_ entry: CatalogEntry, choices: [String: [String]]?, date: String) -> [String] {
        var out: [String] = []
        for u in entry.unscored ?? [] {
            if let until = u.until, until < date { continue }
            if let when = datesText(from: u.from, until: u.until) { out.append("\(u.text), \(when)") } else { out.append(u.text) }
        }
        let resolved = resolveChoices(entry, saved: choices).choices
        for option in entry.options ?? [] {
            for c in option.choices where c.unscored != nil && resolved[option.id]?.contains(c.id) == true { out.append(c.unscored!) }
        }
        return out
    }

    /// Days from `from` to `to` (both YYYY-MM-DD).
    public static func daysBetween(_ from: String, _ to: String) -> Int {
        func day(_ s: String) -> Int {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let p = s.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, let date = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return 0 }
            return Int((date.timeIntervalSince1970 / 86_400).rounded())
        }
        return day(to) - day(from)
    }

    public static func isStale(_ entry: CatalogEntry, date: String) -> Bool {
        daysBetween(entry.source.checkedOn, date) > staleAfterDays
    }

    // MARK: Search

    /// Lowercase words without accents: "Café Rewards+" -> ["cafe", "rewards"].
    public static func searchWords(_ text: String) -> [String] {
        let stripped = String(String.UnicodeScalarView(text.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }))
        var words: [String] = []
        var current = ""
        for scalar in stripped.lowercased().unicodeScalars {
            if (scalar.value >= 0x61 && scalar.value <= 0x7A) || (scalar.value >= 0x30 && scalar.value <= 0x39) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    public enum Filter: String, Codable, Sendable, CaseIterable {
        case noAnnualFee, noForeignFee, cash, travel, airline, hotel
        var kind: CatalogKind? { CatalogKind(rawValue: rawValue) }
    }

    /// Every query word must start some word of the name, issuer, issuer aliases
    /// or aliases. An empty query leaves out discontinued cards. Fee filters all
    /// hold; kind filters match any picked. Catalog order.
    public static func search(_ catalog: CatalogFile, query: String, filters: [Filter] = []) -> [CatalogEntry] {
        let q = searchWords(query)
        let kinds = filters.compactMap(\.kind)
        return catalog.cards.filter { e in
            if q.isEmpty && e.status == .discontinued { return false }
            if filters.contains(.noAnnualFee) && e.annualFeeUsd != 0 { return false }
            if filters.contains(.noForeignFee) && e.card.foreignFeePct != 0 { return false }
            if !kinds.isEmpty && !kinds.contains(e.kind) { return false }
            if q.isEmpty { return true }
            let words = searchWords(([e.card.name, e.issuer] + (catalog.issuerAliases?[e.issuer] ?? []) + (e.aliases ?? [])).joined(separator: " "))
            return q.allSatisfy { w in words.contains { $0.hasPrefix(w) } }
        }
    }

    // MARK: Would be your pick for

    /// Every category except a hidden umbrella with children (gas_ev).
    public static var purchaseCategories: [String] {
        Categories.all.filter { !Categories.isUmbrella($0) }
    }

    /// Categories where the preview assumes an online purchase.
    public static let onlineCategories: [String] = [
        "us_online_retail", "amazon", "online_grocery", "streaming", "chase_travel", "amex_travel_prepaid_hotel", "aa_hotels_cars", "vacation_rental",
    ]

    /// Where this card would be the pick, with and without it, for US purchases
    /// on `date`. The card counts as turned on; one already in the file keeps its place.
    public static func wouldBePickFor(_ card: Card, in file: CardsFile, options: EngineOptions, date: String) -> [String] {
        var on = card
        on.enabled = nil
        var next = file
        if let i = file.cards.firstIndex(where: { $0.id == card.id }) { next.cards[i] = on } else { next.cards.append(on) }
        var opts = options
        opts.disabledCards = (options.disabledCards ?? []).filter { $0 != card.id }
        let engine = Engine(file: next)
        return purchaseCategories.filter { category in
            let channel: Channel = onlineCategories.contains(category) ? .online : .inStore
            return engine.recommend(PurchaseContext(category: category, channel: channel, date: date), options: opts).cardId == card.id
        }
    }

    /// Every string in the catalog, for the card-number guard.
    public static func allStrings(_ file: CatalogFile) -> [String] {
        guard let data = try? JSONEncoder().encode(file), let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var out: [String] = []
        func walk(_ v: Any) {
            if let s = v as? String { out.append(s) }
            else if let a = v as? [Any] { a.forEach(walk) }
            else if let d = v as? [String: Any] { for (k, x) in d { out.append(k); walk(x) } }
        }
        walk(object)
        return out
    }
}
