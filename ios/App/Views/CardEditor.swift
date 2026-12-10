import SwiftUI
import BestCardEngine
import CardPickerCore

struct CardEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var card: Card
    /// Called after a successful Save (the catalog sheet closes too).
    var onSaved: (() -> Void)?
    @State private var problem: String?
    /// The last-digits field as typed; nil until edited. Checked at Save.
    @State private var lastDigits: String?

    init(card: Card, onSaved: (() -> Void)? = nil) {
        _card = State(initialValue: card)
        self.onSaved = onSaved
    }

    /// Currencies with a point value, plus every catalog currency (Save fills
    /// in the catalog default for a new one).
    private var currencies: [String] {
        Set(model.data.cardsFile.pointValuesCents.keys).union(model.catalog.currencies.keys)
            .sorted { Format.currency($0, catalog: model.catalog) < Format.currency($1, catalog: model.catalog) }
    }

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
                        ForEach(currencies, id: \.self) { Text(Format.currency($0, catalog: model.catalog)).tag($0) }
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
        var next = model.data
        next.save(card, catalog: model.catalog)
        if let first = CardsValidator.validate(next.cardsFile).first {
            problem = first.message
            return
        }
        let saved = card
        model.update { $0.save(saved, catalog: model.catalog) }
        dismiss()
        onSaved?()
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
            NumberField(title: "Cap ($, blank for none)", value: Binding(
                get: { rule.capUsdPerYear ?? 0 },
                set: {
                    rule.capUsdPerYear = $0 > 0 ? $0 : nil
                    // A period or group without an amount is refused at Save.
                    if rule.capUsdPerYear == nil { rule.capPeriod = nil; rule.capGroup = nil }
                }))
            if rule.capUsdPerYear != nil {
                Picker("Cap resets", selection: Binding(get: { rule.capPeriod ?? .year }, set: { rule.capPeriod = $0 == .year ? nil : $0 })) {
                    Text("Every year").tag(CapPeriod.year)
                    Text("Every quarter").tag(CapPeriod.quarter)
                    Text("Every month").tag(CapPeriod.month)
                }
            }
            if let dates = Catalog.datesText(from: rule.from, until: rule.until) {
                Text("Applies \(dates)").font(.caption).foregroundStyle(.secondary)
            }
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
