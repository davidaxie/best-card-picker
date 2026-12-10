import SwiftUI
import BestCardEngine
import CardPickerCore

/// The card editor (Settings > My cards): same fields as the extension's
/// options page. Pushed inside Settings' navigation stack.
struct CardsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Card?

    var body: some View {
        List {
            Section {
                ForEach(model.data.cardsFile.cards) { card in
                    Button { editing = card } label: {
                        HStack {
                            CardBadge(card: card)
                            VStack(alignment: .leading) {
                                Text(card.name).font(.headline)
                                Text(summary(card)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            if !card.isEnabled { Text("Off").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("card-\(card.id)")
                }
                .onDelete { idx in model.update { $0.cardsFile.cards.remove(atOffsets: idx) } }
                .onMove { from, to in model.update { $0.cardsFile.cards.move(fromOffsets: from, toOffset: to) } }
            } footer: {
                Text("Card order breaks the last tie. Only a nickname and optional last 4 or 5 digits are stored, never a card number.")
            }
            Section("Caps reached") {
                CapToggles()
            }
        }
        .navigationTitle("My cards")
        .toolbar {
            // Leading would hide the back button, so Edit sits with +.
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = Card(id: "card-\(Int(Date().timeIntervalSince1970))", name: "New card", network: "visa",
                                   currency: "cash", foreignFeePct: 0, baseRate: 1, rules: [])
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { card in
            CardEditor(card: card)
        }
    }

    private func summary(_ card: Card) -> String {
        let rules = card.rules.map { "\(Engine.formatRate($0.rate, currency: card.currency)) \(Categories.inSentence($0.category))" }
        return (rules + ["\(Engine.formatRate(card.baseRate, currency: card.currency)) else"]).joined(separator: ", ")
    }
}

/// Manual "cap reached" switches for every capped rule (PRD default).
struct CapToggles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let capped = model.data.cardsFile.cards.flatMap { card in
            card.rules.filter { $0.capUsdPerYear != nil }.map { (card, $0) }
        }
        if capped.isEmpty { Text("No capped rules.").foregroundStyle(.secondary) }
        ForEach(Array(capped.enumerated()), id: \.offset) { _, pair in
            let (card, rule) = pair
            Toggle(isOn: Binding(
                get: { model.data.capReached(cardId: card.id, category: rule.category) },
                set: { on in model.update { $0.setCap(cardId: card.id, category: rule.category, reached: on) } })) {
                VStack(alignment: .leading) {
                    Text("\(card.shortCode ?? card.name) \(Categories.inSentence(rule.category))")
                    Text("\(Format.usd(rule.capUsdPerYear ?? 0)) a year at \(Engine.formatRate(rule.rate, currency: card.currency))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("cap-\(card.id)-\(rule.category)")
        }
    }
}

struct CardEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var card: Card
    @State private var problem: String?
    /// The last-digits field as typed; nil until edited. Checked at Save.
    @State private var lastDigits: String?

    private var currencies: [String] { model.data.cardsFile.pointValuesCents.keys.sorted() }

    var body: some View {
        NavigationStack {
            Form {
                Section("Card") {
                    TextField("Nickname", text: $card.name).accessibilityIdentifier("cardName")
                    TextField("Badge code (e.g. GOLD)", text: Binding(get: { card.shortCode ?? "" }, set: { card.shortCode = $0.isEmpty ? nil : $0 }))
                    TextField("Last 4 or 5 digits (optional)", text: Binding(
                        get: { lastDigits ?? card.last4 ?? "" },
                        set: { lastDigits = $0 }))
                        .keyboardType(.numberPad)
                    Toggle("Use this card", isOn: Binding(get: { card.isEnabled }, set: { card.enabled = $0 ? nil : false }))
                }
                Section("Earning") {
                    Picker("Network", selection: $card.network) {
                        ForEach(["visa", "mastercard", "amex", "discover"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Currency", selection: $card.currency) {
                        ForEach(currencies, id: \.self) { Text(Format.currency($0)).tag($0) }
                    }
                    NumberField(title: Engine.isCashCurrency(card.currency) ? "Base rate (%)" : "Base rate (x)", value: $card.baseRate, required: true)
                        .accessibilityIdentifier("baseRate")
                    NumberField(title: "Foreign fee (%)", value: $card.foreignFeePct, required: true)
                }
                Section("Bonus rules") {
                    ForEach($card.rules.indices, id: \.self) { i in
                        RuleEditor(rule: $card.rules[i], currency: card.currency)
                    }
                    .onDelete { card.rules.remove(atOffsets: $0) }
                    Button("Add rule") { card.rules.append(Rule(category: "restaurant", rate: 2)) }
                }
                Section {
                    ForEach($card.preferredFor.unwrapped.indices, id: \.self) { i in
                        Picker("Category", selection: $card.preferredFor.unwrapped[i].category) {
                            ForEach(Categories.all, id: \.self) { Text(Categories.label($0)).tag($0) }
                        }
                        TextField("Why (e.g. free checked bag)", text: $card.preferredFor.unwrapped[i].reason)
                    }
                    .onDelete { card.preferredFor?.remove(atOffsets: $0) }
                    Button("Add perk preference") {
                        card.preferredFor = (card.preferredFor ?? []) + [PerkPreference(category: "airline_direct", reason: "")]
                    }
                } header: { Text("Perk preference") } footer: {
                    Text("This card ranks first in these categories even if another card earns more points.")
                }
                if let note = card.note {
                    Section("Note") { Text(note).font(.footnote) }
                }
            }
            .keyboardDoneButton()
            .alert("Can't save this card", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
            .navigationTitle(card.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.accessibilityIdentifier("saveCard")
                }
            }
        }
    }

    private func save() {
        if let typed = lastDigits {
            // Same check as the extension: 4 or 5 ASCII digits or blank. A pasted
            // card number is refused, never cut down to its first 5 digits.
            switch CardsValidator.checkLastDigitsInput(typed) {
            case .empty: card.last4 = nil
            case .digits(let digits): card.last4 = digits
            case .invalid(let message):
                // Take a pasted card number off the screen; the field shows the saved digits again.
                lastDigits = nil
                problem = "\(card.name): \(message)"
                return
            }
        }
        if card.preferredFor?.isEmpty == true { card.preferredFor = nil }
        var file = model.data.cardsFile
        if let i = file.cards.firstIndex(where: { $0.id == card.id }) { file.cards[i] = card } else { file.cards.append(card) }
        if let first = CardsValidator.validate(file).first {
            problem = first.message
            return
        }
        model.update { $0.cardsFile = file }
        dismiss()
    }
}

struct RuleEditor: View {
    @Binding var rule: Rule
    let currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Category", selection: $rule.category) {
                ForEach(Categories.all, id: \.self) { Text(Categories.label($0)).tag($0) }
            }
            NumberField(title: Engine.isCashCurrency(currency) ? "Rate (%)" : "Rate (x)", value: $rule.rate)
            NumberField(title: "Yearly cap ($, blank for none)", value: Binding(
                get: { rule.capUsdPerYear ?? 0 },
                set: { rule.capUsdPerYear = $0 > 0 ? $0 : nil }))
            Toggle("US only", isOn: Binding(get: { rule.usOnly ?? false }, set: { rule.usOnly = $0 ? true : nil }))
            Toggle("Marked verify", isOn: Binding(get: { rule.verify ?? false }, set: { rule.verify = $0 ? true : nil }))
        }
        .padding(.vertical, 4)
    }
}

struct NumberField: View {
    let title: String
    @Binding var value: Double
    /// Blank stays blank (NaN) so Save refuses it, instead of becoming 0.
    /// A cleared foreign fee must not turn a fee card into a no-fee card.
    var required = false
    @State private var text = ""

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
                .onChange(of: text) { _, new in
                    if let v = CardsValidator.parseNumberInput(new) { value = v }
                    else if new.isEmpty { value = required ? .nan : 0 }
                }
        }
        .onAppear { text = value.isNaN || (value == 0 && !required) ? "" : Engine.formatNumber(value) }
    }
}

extension Optional where Wrapped == [PerkPreference] {
    /// Binding helper: treat nil as an empty list.
    var unwrapped: [PerkPreference] {
        get { self ?? [] }
        set { self = newValue }
    }
}
