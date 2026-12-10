import Foundation

/// The canonical categories, in data/categories.json order. Labels, reason
/// phrases and the parent map come from the bundled copy of that file, so both
/// apps show the same words and fall back the same way.
public enum Categories {
    struct Entry: Decodable {
        var id: String
        var label: String
        var phrase: String
        var parent: String?
        var hidden: Bool?
        var proper: Bool?
    }
    struct File: Decodable { var categories: [Entry] }

    static let ordered: [Entry] = {
        guard let url = BundledData.categoriesURL,
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.categories
    }()
    static let entries: [String: Entry] = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// Every category, for the rule editor (brand categories included).
    public static let all: [String] = ordered.map(\.id)
    /// Categories a purchase can be picked as (grid, place category): hidden ones left out.
    public static let purchasable: [String] = ordered.filter { $0.hidden != true }.map(\.id)

    /// "Restaurants and food delivery"
    public static func label(_ category: String) -> String { entries[category]?.label ?? category }
    /// "at restaurants"
    public static func phrase(_ category: String) -> String { entries[category]?.phrase ?? "on \(category)" }
    /// Rules on the parent apply when a card has none on this category.
    public static func parent(_ category: String) -> String? { entries[category]?.parent }
    /// Hidden from purchase pickers; still a rule category.
    public static func isHidden(_ category: String) -> Bool { entries[category]?.hidden == true }

    /// A hidden category with children (gas_ev): rules may use it to cover
    /// every child, but a purchase or a merchant is always one of the children.
    public static func isUmbrella(_ category: String) -> Bool {
        isHidden(category) && parents.contains(category)
    }
    private static let parents = Set(entries.values.compactMap(\.parent))

    /// The category, then its parent, grandparent and so on. Same as
    /// categoryChain in src/engine/recommend.ts.
    public static func chain(_ category: String) -> [String] {
        var out: [String] = []
        var current: String? = category
        while let c = current, !out.contains(c) {
            out.append(c)
            current = parent(c)
        }
        return out
    }

    /// The label for use mid-sentence: "Likely restaurants and food delivery".
    /// Names stay as written: a proper name marked in categories.json ("Delta
    /// Air Lines"), an acronym ("US supermarkets") or a two-word proper name
    /// ("American Airlines", "Chase Travel portal").
    /// Same rule as categoryInSentence in src/shared/view.ts.
    public static func inSentence(_ category: String) -> String {
        let text = label(category)
        if entries[category]?.proper == true { return text }
        let words = text.split(separator: " ")
        guard let first = words.first, let initial = first.first else { return text }
        let isAcronym = first.count > 1 && first.allSatisfy(\.isUppercase)
        let isProperName = words.count > 1 && words[1].first?.isUppercase == true
        if isAcronym || isProperName { return text }
        return initial.lowercased() + text.dropFirst()
    }
}

/// The shared card rules engine: a Swift port of src/engine/recommend.ts and
/// merchant.ts, following docs/ENGINE_SPEC.md. Both ports pass
/// data/golden_tests.json.
public struct Engine: Sendable {
    public let file: CardsFile
    /// The two merchant lists in search order: cards.json, then merchants.json.
    public let merchantLists: [[Merchant]]

    public init(file: CardsFile, extraMerchants: [Merchant] = []) {
        self.file = file
        self.merchantLists = [file.merchants ?? [], extraMerchants]
    }

    // MARK: Merchant resolution (spec "Merchant resolution")

    public enum MerchantKey: Equatable, Sendable {
        case host(String)
        case name(String)
    }

    /// Step 1: decide whether the string is a host or a place name.
    public static func merchantKey(_ raw: String) -> MerchantKey {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let cut = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<cut]) }
        if let colon = s.lastIndex(of: ":"), s[s.index(after: colon)...].allSatisfy(\.isNumber) {
            s = String(s[..<colon])
        }
        if s.hasSuffix(".") { s.removeLast() }
        if s.contains("."), !s.contains(where: { $0.isWhitespace }) { return .host(s) }
        return .name(raw)
    }

    public func merchant(for raw: String?) -> Merchant? {
        guard let raw else { return nil }
        switch Self.merchantKey(raw) {
        case .host(let host): return lookupHost(host)
        case .name(let name): return lookupName(name)
        }
    }

    /// Step 2: longest suffix first, down to the last two labels.
    func lookupHost(_ host: String) -> Merchant? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2 else { return nil }
        for i in 0...(labels.count - 2) {
            let suffix = labels[i...].joined(separator: ".")
            for list in merchantLists {
                if let hit = list.first(where: { $0.match.contains(".") && $0.match.lowercased() == suffix }) {
                    return hit
                }
            }
        }
        return nil
    }

    /// Step 3: brands (no dot) match when the name equals the brand or starts
    /// with brand + " ". Longest brand wins; ties go to the earlier entry.
    func lookupName(_ raw: String) -> Merchant? {
        let name = Self.normalize(raw)
        guard !name.isEmpty else { return nil }
        var best: Merchant?
        var bestLength = 0
        for list in merchantLists {
            for m in list where !m.match.contains(".") {
                let brand = Self.normalize(m.match)
                guard !brand.isEmpty, brand.count > bestLength else { continue }
                if name == brand || name.hasPrefix(brand + " ") {
                    best = m
                    bestLength = brand.count
                }
            }
        }
        return best
    }

    /// Lowercase; delete ' and U+2019; each run of characters outside
    /// [a-z0-9] becomes one space; trim.
    public static func normalize(_ s: String) -> String {
        var out = ""
        var pendingSpace = false
        for ch in s.lowercased() where ch != "'" && ch != "\u{2019}" {
            if let a = ch.asciiValue, (a >= 97 && a <= 122) || (a >= 48 && a <= 57) {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(ch)
            } else {
                pendingSpace = true
            }
        }
        return out
    }

    // MARK: Context

    public func isForeign(_ ctx: PurchaseContext) -> Bool {
        if ctx.foreign == true { return true }
        if let c = ctx.currency, c.uppercased() != "USD" { return true }
        if let c = ctx.country, c.uppercased() != "US" { return true }
        return false
    }

    func pointValues(_ options: EngineOptions) -> [String: Double] {
        file.pointValuesCents.merging(options.pointValuesCents ?? [:]) { _, new in new }
    }

    // MARK: Scoring (spec "Scoring")

    /// sign(x) * roundHalfAwayFromZero(|x| * 10000) / 10000, with -0 as 0.
    public static func round4(_ x: Double) -> Double {
        let r = (abs(x) * 10000).rounded(.toNearestOrAwayFromZero) / 10000
        let signed = x < 0 ? -r : r
        return signed == 0 ? 0 : signed
    }

    /// The cap switch a capped rule reads: Caps.key, as capKey in src/engine/caps.ts.
    static func capEntry(_ options: EngineOptions, cardId: String, rule: Rule) -> CapEntry? {
        options.capState?[cardId]?[Caps.key(rule)]
    }

    /// A capped rule whose cap was marked reached or spent. A rule without a
    /// cap never is.
    static func capReached(_ options: EngineOptions, card: Card, rule: Rule) -> Bool {
        guard let cap = rule.capUsdPerYear,
              let entry = capEntry(options, cardId: card.id, rule: rule) else { return false }
        if entry.reached == true { return true }
        if let used = entry.usedUsd, used >= cap { return true }
        return false
    }

    /// A real calendar date written YYYY-MM-DD. Same check as isValidDate in
    /// src/engine/recommend.ts.
    public static func isValidDate(_ s: String?) -> Bool {
        guard let s, s.utf8.count == 10 else { return false }
        let bytes = Array(s.utf8)
        for (i, b) in bytes.enumerated() {
            if i == 4 || i == 7 { if b != UInt8(ascii: "-") { return false } }
            else if b < UInt8(ascii: "0") || b > UInt8(ascii: "9") { return false }
        }
        guard let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.suffix(2)) else { return false }
        guard (1...12).contains(m), d >= 1 else { return false }
        let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
        return d <= days
    }

    /// An undated rule always applies. A rule with from or until needs a valid
    /// date with from <= date <= until; without one it never applies.
    public static func ruleActive(_ rule: Rule, date: String?) -> Bool {
        if rule.from == nil && rule.until == nil { return true }
        guard isValidDate(date), let date else { return false }
        if let from = rule.from, date < from { return false }
        if let until = rule.until, date > until { return false }
        return true
    }

    /// Highest rate wins; the first one on equal rate.
    static func highest(_ rules: [Rule]) -> Rule? {
        var best: Rule?
        for r in rules where best == nil || r.rate > best!.rate { best = r }
        return best
    }

    /// The highest eligible rule on the category, else on its parent, else on
    /// the grandparent, and so on (spec "Rule selection").
    public static func selectRule(card: Card, category: String, foreign: Bool, options: EngineOptions, date: String?) -> Rule? {
        let eligible = card.rules.filter { rule in
            !(rule.usOnly == true && foreign) && !capReached(options, card: card, rule: rule) && ruleActive(rule, date: date)
        }
        for c in Categories.chain(category) {
            if let best = highest(eligible.filter { $0.category == c }) { return best }
        }
        return nil
    }

    public func score(card: Card, category: String, foreign: Bool, options: EngineOptions, pointValues: [String: Double], date: String? = nil) -> CardScore {
        let applied = Self.selectRule(card: card, category: category, foreign: foreign, options: options, date: date)
        let rate = applied.map { max($0.rate, card.baseRate) } ?? card.baseRate
        let cents = Self.round4(rate * (pointValues[card.currency] ?? 0) - (foreign ? card.foreignFeePct : 0))
        let perk = card.preferredFor?.first { $0.category == category }
        let basis: Basis
        if perk != nil { basis = .perk }
        else if let applied, applied.rate > card.baseRate { basis = .bonus }
        else { basis = .base }
        return CardScore(cardId: card.id, rate: rate, centsPerDollar: cents, basis: basis, appliedRule: applied, perkReason: perk?.reason)
    }

    static func networkRank(_ network: String) -> Int {
        switch network.lowercased() {
        case "visa", "mastercard": return 0
        case "discover": return 1
        case "amex": return 2
        default: return 3
        }
    }

    public func recommend(_ ctx: PurchaseContext, options: EngineOptions = .init()) -> Recommendation {
        let merchant = merchant(for: ctx.merchant)
        let category = ctx.category ?? merchant?.category ?? "general"
        let foreign = isForeign(ctx)
        let accepted: Set<String>? = (ctx.acceptedNetworks
            ?? (ctx.channel == .inStore ? merchant?.inStoreNetworks : merchant?.onlineNetworks))
            .map { Set($0.map { $0.lowercased() }) }
        let disabled = Set(options.disabledCards ?? [])
        let indexed = file.cards.enumerated().filter { _, card in
            card.isEnabled && !disabled.contains(card.id) && (accepted?.contains(card.network.lowercased()) ?? true)
        }
        let candidates = indexed.map(\.element)

        var warnings: [EngineWarning] = []

        guard !candidates.isEmpty else {
            warnings.append(EngineWarning(code: .noAcceptedCard, message: "None of your cards are accepted here."))
            return Recommendation(cardId: nil, rate: nil, centsPerDollar: nil, basis: nil, category: category, foreign: foreign,
                                  reason: "None of your cards are accepted here.", runnerUp: nil, warnings: warnings,
                                  merchant: merchant, ranked: [])
        }

        let pv = pointValues(options)
        let preferCash = options.preferCashOnTie ?? true
        let byId = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        let indexOf = Dictionary(uniqueKeysWithValues: indexed.map { ($0.element.id, $0.offset) })
        let ranked = candidates
            .map { score(card: $0, category: category, foreign: foreign, options: options, pointValues: pv, date: ctx.date) }
            .sorted { a, b in
                let ca = byId[a.cardId]!, cb = byId[b.cardId]!
                // Abroad, a card with a foreign fee never beats a no-fee card (spec "Ranking" step 0).
                if foreign {
                    let aFee = ca.foreignFeePct > 0, bFee = cb.foreignFeePct > 0
                    if aFee != bFee { return bFee }
                }
                let aPerk = a.basis == .perk, bPerk = b.basis == .perk
                if aPerk != bPerk { return aPerk }
                if a.centsPerDollar != b.centsPerDollar { return a.centsPerDollar > b.centsPerDollar }
                let aCash = Self.isCashCurrency(ca.currency), bCash = Self.isCashCurrency(cb.currency)
                if aCash != bCash { return preferCash ? aCash : bCash }
                let ra = Self.networkRank(ca.network), rb = Self.networkRank(cb.network)
                if ra != rb { return ra < rb }
                return indexOf[a.cardId]! < indexOf[b.cardId]!
            }

        let best = ranked[0]
        let card = byId[best.cardId]!
        let runner = ranked.count > 1 ? ranked[1] : nil

        let feeCards = candidates.filter { $0.foreignFeePct > 0 }
        if foreign, card.foreignFeePct > 0 {
            // Only fee cards are left, so don't tell the user to avoid the card we pick.
            warnings.append(EngineWarning(code: .foreignFees, message: "Foreign purchase: none of your no-fee cards can be used here, so \(card.name) adds its \(Self.formatNumber(card.foreignFeePct))% fee."))
        } else if foreign, !feeCards.isEmpty {
            let list = feeCards.map { "\($0.name) (\(Self.formatNumber($0.foreignFeePct))% fee)" }.joined(separator: ", ")
            warnings.append(EngineWarning(code: .foreignFees, message: "Foreign purchase: avoid \(list)."))
        }

        if ctx.mayNotTakeAmex == true || merchant?.mayNotTakeAmex == true, card.network.lowercased() == "amex" {
            let alt = ranked.first { byId[$0.cardId]?.network.lowercased() != "amex" }.flatMap { byId[$0.cardId]?.name }
            warnings.append(EngineWarning(code: .mayNotTakeAmex, message: "This site may not take Amex.\(alt.map { " Backup: \($0)." } ?? "")"))
        }
        if let rule = best.appliedRule, let cap = rule.capUsdPerYear,
           let used = Self.capEntry(options, cardId: card.id, rule: rule)?.usedUsd,
           used >= 0.9 * cap, used < cap {
            let period = (rule.capPeriod ?? .year).adjective
            warnings.append(EngineWarning(code: .capNearLimit, message: "\(card.name) is near its $\(Self.formatNumber(cap)) \(period) cap \(Categories.phrase(category))."))
        }
        if let rule = best.appliedRule, rule.verify == true {
            warnings.append(EngineWarning(code: .verifyRule, message: "\(card.name) \(Self.formatRate(rule.rate, currency: card.currency)) \(Categories.phrase(rule.category)) is marked verify. Check the issuer's terms."))
        }
        if foreign, card.verify?.contains("foreignFeePct") == true {
            warnings.append(EngineWarning(code: .verifyCard, message: "\(card.name)'s \(Self.formatNumber(card.foreignFeePct))% foreign fee is marked verify."))
        }
        if let merchant, merchant.verify == true {
            warnings.append(EngineWarning(code: .verifyMerchant, message: "\(merchant.name ?? merchant.match): \(merchant.note ?? "category or card acceptance is marked verify.")"))
        }

        return Recommendation(
            cardId: best.cardId, rate: best.rate, centsPerDollar: best.centsPerDollar, basis: best.basis,
            category: category, foreign: foreign,
            reason: reason(for: best, card: card, category: category, foreign: foreign),
            runnerUp: runner.map { RunnerUp(cardId: $0.cardId, centsPerDollar: $0.centsPerDollar) },
            warnings: warnings, merchant: merchant, ranked: ranked)
    }

    // MARK: Text (spec "Reason text", not compared by golden tests)

    /// Up to 4 decimals, trailing zeros dropped: 4, 1.5, 3.6.
    public static func formatNumber(_ x: Double) -> String {
        let r = round4(x)
        if r == r.rounded() { return String(Int(r)) }
        var s = String(format: "%.4f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    /// JavaScript `String(Math.round(x * 100) / 100)`: "8", "3.6", "2.9".
    public static func formatCentsShort(_ x: Double) -> String {
        let r = (x * 100 + 0.5).rounded(.down) / 100
        if r == r.rounded() { return String(Int(r)) }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    /// Cash back currencies show rates as percent: `cash` and any id ending in `_cash` (bofa_cash).
    public static func isCashCurrency(_ currency: String) -> Bool {
        currency == "cash" || currency.hasSuffix("_cash")
    }

    /// "4x" for points cards, "3%" for cash back.
    public static func formatRate(_ rate: Double, currency: String) -> String {
        isCashCurrency(currency) ? "\(formatNumber(rate))%" : "\(formatNumber(rate))x"
    }

    /// One decimal always: "8.0".
    public static func formatCents(_ cents: Double) -> String {
        String(format: "%.1f", cents)
    }

    /// Same text as reasonFor() in src/engine/recommend.ts.
    public func reason(for score: CardScore, card: Card, category: String, foreign: Bool) -> String {
        let rate = Self.isCashCurrency(card.currency) ? "\(Self.formatNumber(score.rate))% cash back" : "\(Self.formatNumber(score.rate))x"
        let value = "about \(Self.formatCentsShort(score.centsPerDollar)) cents per dollar"
        let fee = foreign && card.foreignFeePct > 0 ? " after the \(Self.formatNumber(card.foreignFeePct))% foreign fee" : ""
        switch score.basis {
        case .perk: return "Perk pick: \(score.perkReason ?? "") (\(rate), \(value)\(fee))"
        case .bonus: return "\(rate) \(Categories.phrase(category)), \(value)\(fee)"
        case .base: return "\(rate) on everything else, \(value)\(fee)"
        }
    }
}
