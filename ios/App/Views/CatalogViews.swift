import PassKit
import SwiftUI
import BestCardEngine
import CardPickerCore

/// Cards > Add a card (PRD 6.2): search the catalog by name, issuer or
/// nickname, browse by issuer, filter, open a card's preview and add it.
/// After Add the same sheet becomes "I just got this card" (PRD 6.5).
struct CatalogSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var filters: Set<Catalog.Filter> = []
    @State private var added: AddedCard?
    @State private var custom: Card?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let added {
                // The next step slides in like a pushed screen, so the swap reads as progress.
                JustGotItView(added: added) { dismiss() }
                    .transition(reduceMotion ? .opacity : .push(from: .trailing))
            } else {
                catalog
                    .transition(reduceMotion ? .opacity : .push(from: .trailing))
            }
        }
        .animation(Design.Motion.content, value: added == nil)
    }

    private var catalog: some View {
        NavigationStack {
            List {
                // The catalog note shows before any scrolling: under the chips while
                // browsing, after the few search results while searching, so at large
                // text sizes it never pushes the results under the keyboard.
                let browsing = Catalog.searchWords(query).isEmpty
                Section {
                    filterChips
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } footer: {
                    if browsing { catalogNote }
                }
                let results = Catalog.search(model.catalog, query: query, filters: Array(filters))
                if results.isEmpty {
                    Text(query.isEmpty ? "No catalog card has all of these." : "No catalog card matches “\(query)”.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("catalogNoMatch")
                } else if browsing {
                    ForEach(Self.byIssuer(results), id: \.issuer) { group in
                        Section(group.issuer) { ForEach(group.entries) { row($0) } }
                    }
                } else {
                    Section { ForEach(results) { row($0) } }
                }
                Section {
                    Button("Can't find your card? Create a custom card") {
                        custom = Card(id: "card-\(Int(Date().timeIntervalSince1970))", name: "New card", network: "visa",
                                      currency: "cash", foreignFeePct: 0, baseRate: 1, rules: [])
                    }
                    .accessibilityIdentifier("createCustomCard")
                } footer: {
                    if !browsing { catalogNote }
                }
            }
            .listSectionSpacing(.compact)
            .contentMargins(.top, 4, for: .scrollContent)   // the chips sit right under the search field
            .navigationTitle("Add a card")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Card, bank or nickname (CSP, Amex Plat)")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationDestination(for: CardRoute.self) { CardDetailView(route: $0) { added = $0 } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(item: $custom) { card in
                CardEditor(card: card) { dismiss() }
            }
        }
    }

    private var catalogNote: some View {
        Text("Card catalog from \(Catalog.dateText(model.catalog.updated)). Card terms change; your card agreement wins.")
            .accessibilityIdentifier("catalogNote")
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Design.Space.s) {
                ForEach(Catalog.Filter.allCases, id: \.self) { filter in
                    let on = filters.contains(filter)
                    Button {
                        withAnimation(Design.Motion.select) {
                            if on { filters.remove(filter) } else { filters.insert(filter) }
                        }
                    } label: {
                        Text(Self.label(filter))
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, Design.Space.m).padding(.vertical, 6)
                            .frame(minHeight: 32)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            // A fill, not a background colour: it shows on the grouped list's grey too.
                            .background(on ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                            // A 32-point chip with a 44-point target.
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("filter-\(filter.rawValue)")
                }
            }
            .padding(.horizontal, Design.Space.l)
        }
        .sensoryFeedback(.selection, trigger: filters)
    }

    private func row(_ entry: CatalogEntry) -> some View {
        NavigationLink(value: CardRoute.catalog(entry.catalogId)) {
            CatalogRow(entry: entry, aliasMatch: Catalog.aliasMatch(entry, query: query))
        }
        .accessibilityIdentifier("catalog-\(entry.catalogId)")
    }

    static func label(_ filter: Catalog.Filter) -> String {
        switch filter {
        case .noAnnualFee: "No annual fee"
        case .noForeignFee: "No foreign fee"
        case .cash: "Cash back"
        case .travel: "Travel"
        case .airline: "Airline"
        case .hotel: "Hotel"
        }
    }

    /// Issuers in catalog order (most common cards first, PRD 6.2).
    static func byIssuer(_ entries: [CatalogEntry]) -> [(issuer: String, entries: [CatalogEntry])] {
        var groups: [(issuer: String, entries: [CatalogEntry])] = []
        for e in entries {
            if let i = groups.firstIndex(where: { $0.issuer == e.issuer }) { groups[i].entries.append(e) } else { groups.append((e.issuer, [e])) }
        }
        return groups
    }
}

/// A catalog search result: face, name, issuer and fee, top earn lines.
struct CatalogRow: View {
    @Environment(AppModel.self) private var model
    let entry: CatalogEntry
    var aliasMatch: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = CardFace.rowLayout(typeSize)
        layout {
            CardFace(art: .of(entry))
                .accessibilityHidden(true)   // the row reads the name once, from the text
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.card.name).font(.headline)
                Text("\(entry.issuer) · \(Catalog.feeText(entry))").font(.caption).foregroundStyle(.secondary)
                Text(Catalog.earnSummary(Catalog.instantiate(entry), date: Today.string())).font(.caption)
                if let aliasMatch {
                    Text("Matches “\(aliasMatch)”").font(.caption2).foregroundStyle(.secondary)
                }
                if let status = Catalog.statusText(entry, catalog: model.catalog) {
                    Text(status).font(.caption2.weight(.semibold)).foregroundStyle(Design.Palette.warning)
                }
            }
            // Side by side this pushes the trailing mark to the edge; stacked it would only add a gap.
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if model.data.cardsFile.cards.contains(where: { $0.catalogId == entry.catalogId }) {
                Label("In My cards", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Design.Palette.positive)
                    .accessibilityIdentifier("inMyCards")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Right after Add (PRD 6.5): optional nickname, last digits, a card it
/// replaces, the value of a new rewards currency, and Open Wallet. The card is
/// already saved, so Done always works.
struct JustGotItView: View {
    @Environment(AppModel.self) private var model
    let added: AddedCard
    let onDone: () -> Void

    @State private var nickname = ""
    @State private var lastDigits = ""
    @State private var replaces: String?
    @State private var removeOld = false
    @State private var pointValues: [String: Double] = [:]
    @State private var problem: Problem?

    /// Why Done was refused; every field that failed has been cleared.
    private struct Problem {
        let title: String
        let message: String
    }
    @State private var undoId: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CardFace(art: .of(added.card, catalog: model.catalog), size: .full)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    if let offer = model.undoOffer, offer.id == undoId {
                        HStack {
                            Text("Added to My cards.")
                            Spacer()
                            Button("Undo") {
                                model.undo()
                                onDone()
                            }
                            .accessibilityIdentifier("undoAdd")
                        }
                    }
                }
                ForEach(promptedCurrencies, id: \.self) { currency in
                    pointValueSection(currency)
                }
                Section {
                    TextField("Nickname", text: $nickname)
                        .accessibilityIdentifier("justGotNickname")
                    TextField("Last 4 or 5 digits (optional)", text: $lastDigits)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("justGotDigits")
                } header: { Text("Your card") } footer: {
                    Text("Only the last digits are stored, never the card number.")
                }
                let others = model.data.cardsFile.cards.filter { $0.id != added.card.id }
                if !others.isEmpty {
                    Section {
                        Picker("Replaces", selection: $replaces) {
                            Text("No").tag(String?.none)
                            ForEach(others) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .accessibilityIdentifier("justGotReplaces")
                        if replaces != nil {
                            Picker("Old card", selection: $removeOld) {
                                Text("Turn it off").tag(false)
                                Text("Remove it").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                    } header: { Text("Does this replace one of your cards?") } footer: {
                        Text("For a product change, such as Freedom to Freedom Flex. You can undo it.")
                    }
                }
                if PKPassLibrary.isPassLibraryAvailable() {
                    Section {
                        Button { PKPassLibrary().openPaymentSetup() } label: {
                            Label("Open Wallet to add it to Apple Pay", systemImage: "wallet.pass")
                        }
                        .font(.subheadline)
                        .accessibilityIdentifier("openWallet")
                    } footer: {
                        Text("Opens Apple Wallet's own add-card screen. Card Picker sees nothing from it.")
                    }
                }
            }
            .keyboardDoneButton()
            .navigationTitle("Just got this card?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }.accessibilityIdentifier("justGotDone")
                }
            }
            .alert(problem?.title ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(problem?.message ?? "")
            }
        }
        .interactiveDismissDisabled(edited)
        .onAppear {
            nickname = added.card.name
            undoId = model.undoOffer?.id
            for c in promptedCurrencies { pointValues[c] = model.data.cardsFile.pointValuesCents[c] }
        }
    }

    /// New currencies worth asking about: everything but plain cash back.
    private var promptedCurrencies: [String] {
        added.addedCurrencies.filter { c in c != "cash" || model.catalog.currencies[c]?.tiers != nil }
    }

    private var edited: Bool {
        nickname != added.card.name || !lastDigits.isEmpty || replaces != nil
            || promptedCurrencies.contains { pointValues[$0] != model.data.cardsFile.pointValuesCents[$0] }
    }

    @ViewBuilder
    private func pointValueSection(_ currency: String) -> some View {
        let info = model.catalog.currencies[currency]
        let label = info?.label ?? Format.currency(currency)
        let used = Format.cents(info?.defaultCents ?? 1)
        Section {
            if let tiers = info?.tiers {
                Picker("Rewards tier", selection: Binding(get: { pointValues[currency] ?? tiers[0].cents }, set: { pointValues[currency] = $0 })) {
                    ForEach(tiers, id: \.label) { Text("\($0.label), \(Format.cents($0.cents))¢").tag($0.cents) }
                }
                .accessibilityIdentifier("tier-\(currency)")
            } else {
                NumberField(title: "Cents each", value: Binding(get: { pointValues[currency] ?? info?.defaultCents ?? 1 }, set: { pointValues[currency] = $0 }), required: true)
                    .accessibilityIdentifier("pointValue-\(currency)")
            }
        } header: {
            Text("What's \(label) worth to you?")
        } footer: {
            Text(([info?.estimate == true ? "We used \(used)¢ each (estimate)." : "We used \(used)¢ each, the issuer's cash value."] + [info?.note].compactMap { $0 })
                .joined(separator: " ") + " This value drives every pick; change it any time in Settings.")
        }
    }

    private func finish() {
        // Both fields are checked at once, so a pasted card number leaves every field it is in.
        var digits: String?
        var failed: [(field: String, message: String)] = []
        switch CardsValidator.checkLastDigitsInput(lastDigits) {
        case .empty: digits = nil
        case .digits(let d): digits = d
        case .invalid(let message):
            lastDigits = ""
            failed.append(("the last digits", message))
        }
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if CardsValidator.containsCardNumber(name) {
            nickname = ""
            failed.insert(("the nickname", CardsValidator.nicknameCardNumber), at: 0)
        }
        guard failed.isEmpty else {
            problem = Problem(title: "Can't save " + failed.map(\.field).joined(separator: " or "),
                              message: failed.map(\.message).joined(separator: "\n\n"))
            return
        }
        model.finishAdding(added.card.id, nickname: name, lastDigits: digits, pointValues: pointValues, replaces: replaces, removeOld: removeOld)
        onDone()
    }
}
