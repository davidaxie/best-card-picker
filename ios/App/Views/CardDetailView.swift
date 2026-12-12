import SwiftUI
import BestCardEngine
import CardPickerCore

/// One card (PRD 6.3, 6.7, 6.8): a catalog entry's benefits before adding,
/// or a card in My cards with its Review, Update, quarters, caps, edit,
/// turn off and remove.
struct CardDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let route: CardRoute
    /// Catalog preview only: called after Add.
    var onAdded: ((AddedCard) -> Void)?

    /// Answers picked on this screen: before Add, or to change a category or
    /// re-answer a question an update dropped. May be incomplete for a pick-2 question.
    @State private var answers: [String: [String]] = [:]
    @State private var editing: Card?

    private var today: String { Today.string() }

    private var mine: Card? {
        if case .mine(let id) = route { return model.data.card(id) }
        return nil
    }

    private var entry: CatalogEntry? {
        switch route {
        case .catalog(let id): return model.catalog.entry(id)
        case .mine: return model.catalog.entry(mine?.catalogId)
        }
    }

    /// The card this screen describes. Before Add it gets the id it would
    /// have, so "would be your pick" counts it next to a copy already held.
    private var card: Card? {
        switch route {
        case .mine: return mine
        case .catalog:
            guard let entry else { return nil }
            let id = Catalog.uniqueCardId(entry.catalogId, taken: model.data.cardsFile.cards.map(\.id))
            return Catalog.instantiate(entry, saved: complete(answers, entry)).withId(id)
        }
    }

    var body: some View {
        if let card {
            List {
                header(card)
                if let mine, let entry { catalogPrompts(mine, entry) }
                if mine == nil, let entry, Catalog.addTarget(entry, catalog: model.catalog).catalogId == entry.catalogId {
                    optionSections(entry, current: [:]) { answers = $0 }
                }
                if let mine, let entry, changeable(mine) {
                    optionSections(entry, current: mine.catalogChoices ?? [:]) { choices in
                        model.update { $0.applyCatalog(to: mine.id, catalog: model.catalog, choices: choices) }
                    }
                }
                if let entry, !Catalog.currentQuarters(entry, date: today).isEmpty { quarters(card, entry) }
                earnSection(card)
                pickSection(card)
                if let entry { aboutSections(card, entry) }
                if let mine { yourCard(mine) }
                if let entry { sourceSection(entry) }
            }
            .navigationTitle(mine?.name ?? entry?.card.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if mine == nil, let entry { addBar(entry) }
            }
            .sheet(item: $editing) { CardEditor(card: $0) }
        } else {
            // The card was removed (or undone) while this screen was open.
            ContentUnavailableView("Card removed", systemImage: "creditcard")
                .onAppear { dismiss() }
        }
    }

    // MARK: Header

    private func header(_ card: Card) -> some View {
        Section {
            VStack(spacing: 10) {
                if let art = mine.map({ CardArt.of($0, catalog: model.catalog) }) ?? entry.map(CardArt.of) {
                    CardFace(art: art, size: .full)
                }
                // At large text sizes this list row is sized too short for the face and the text,
                // so each line asks for its full height; otherwise the fee facts end in "…".
                Text(Catalog.factsLine(card: card, entry: entry, today: today))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("cardFacts")
                if let entry, let status = Catalog.statusText(entry, catalog: model.catalog) {
                    Text(status).font(.footnote.weight(.semibold)).foregroundStyle(Design.Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = Catalog.unconfirmedText(entry?.verify) {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if mine == nil, let entry, model.data.cardsFile.cards.contains(where: { $0.catalogId == entry.catalogId }) {
                    Label("In My cards. Adding it again makes a second copy.", systemImage: "checkmark.circle.fill")
                        .font(.footnote).foregroundStyle(Design.Palette.positive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
    }

    // MARK: Review and Update

    @ViewBuilder
    private func catalogPrompts(_ card: Card, _ entry: CatalogEntry) -> some View {
        let review = model.data.needsReview(card.id)
        let update = Catalog.hasUpdate(card, catalog: model.catalog)
        if review || update {
            let invalid = Catalog.resolveChoices(entry, saved: card.catalogChoices).invalid
            let saved = (card.catalogChoices ?? [:]).merging(answers) { _, new in new }
            let theirs = Catalog.instantiate(entry, saved: complete(saved, entry))
            let lines = Catalog.changeLines(mine: card, theirs: theirs, catalog: model.catalog, entry: entry, date: today)
            Section {
                if lines.isEmpty {
                    Text("Only the card's details changed; it earns the same.").font(.callout)
                }
                ForEach(lines, id: \.self) { Text($0).font(.callout) }
                if update, card.catalogEdited == true {
                    Text("You changed this card's rules. Updating replaces them with the catalog's.")
                        .font(.footnote).foregroundStyle(Design.Palette.warning)
                }
                HStack {
                    Button(review ? "Use catalog rules" : "Update card") {
                        let choices = complete(saved, entry)
                        model.update { $0.applyCatalog(to: card.id, catalog: model.catalog, choices: choices) }
                        answers = [:]
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!invalid.allSatisfy { isComplete(answers[$0], entry, option: $0) })
                    .accessibilityIdentifier("updateCard")
                    Spacer()
                    Button("Keep mine") { model.update { $0.keepMine(card.id, catalog: model.catalog) } }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("keepMine")
                }
            } header: {
                Text(review ? "Your rules differ from the catalog"
                     : "New rules (\(entry.issuer), checked \(Catalog.dateText(entry.source.checkedOn)))")
            } footer: {
                if review {
                    Text("Card Picker can't tell whether you changed this card or the catalog has newer rules. Updates are never applied without asking.")
                }
            }
            if !invalid.isEmpty {
                optionSections(entry, current: card.catalogChoices ?? [:], only: invalid) { answers = $0 }
            }
        }
    }

    /// "Change category" is offered while the card has the catalog's rules;
    /// otherwise Update or Reset comes first, so a change never wipes edits.
    private func changeable(_ card: Card) -> Bool {
        card.catalogEdited != true && !Catalog.hasUpdate(card, catalog: model.catalog) && !model.data.needsReview(card.id)
    }

    // MARK: Questions

    /// One section per question. Pick-one questions apply at once; pick-two
    /// questions apply when complete.
    @ViewBuilder
    private func optionSections(_ entry: CatalogEntry, current: [String: [String]], only: [String]? = nil,
                                apply: @escaping ([String: [String]]) -> Void) -> some View {
        let shown = (entry.options ?? []).filter { only?.contains($0.id) ?? true }
        let resolved = Catalog.resolveChoices(entry, saved: current).choices
        ForEach(shown, id: \.id) { option in
            let picked = answers[option.id] ?? resolved[option.id] ?? option.default
            Section {
                ForEach(option.choices, id: \.id) { choice in
                    let on = picked.contains(choice.id)
                    Button {
                        var next = option.pick == 1 ? [choice.id] : (on ? picked.filter { $0 != choice.id } : picked + [choice.id])
                        next = option.choices.map(\.id).filter(next.contains)
                        answers[option.id] = next
                        if next.count == option.pick { apply(resolved.merging(answers) { _, new in new }) }
                    } label: {
                        HStack {
                            Text(choice.label).foregroundStyle(Color.primary)
                            Spacer()
                            if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                    }
                    .disabled(!on && option.pick > 1 && picked.count >= option.pick)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("choice-\(option.id)-\(choice.id)")
                }
            } header: {
                Text(option.question)
            } footer: {
                if option.pick > 1 { Text("Pick \(option.pick). \(picked.count) picked.") }
            }
        }
    }

    /// The answers with each incomplete pick-2 answer left out (its default applies).
    private func complete(_ raw: [String: [String]], _ entry: CatalogEntry) -> [String: [String]]? {
        let out = raw.filter { key, value in key == Catalog.quartersKey || isComplete(value, entry, option: key) }
        return out.isEmpty ? nil : out
    }

    private func isComplete(_ value: [String]?, _ entry: CatalogEntry, option id: String) -> Bool {
        guard let value, let option = entry.options?.first(where: { $0.id == id }) else { return false }
        return value.count == option.pick
    }

    // MARK: Quarters

    private func quarters(_ card: Card, _ entry: CatalogEntry) -> some View {
        Section {
            ForEach(Catalog.currentQuarters(entry, date: today)) { q in
                if let mine {
                    Toggle(isOn: Binding(
                        get: { mine.catalogChoices?[Catalog.quartersKey]?.contains(q.id) == true },
                        set: { on in model.update { $0.setQuarter(q.id, active: on, cardId: mine.id, catalog: model.catalog) } })) {
                        quarterText(q)
                    }
                    .accessibilityIdentifier("quarter-\(q.id)")
                } else {
                    quarterText(q)
                }
            }
        } header: { Text("Rotating 5% categories") } footer: {
            Text(mine == nil
                 ? "After adding, turn on each quarter you activate with the issuer. Card Picker counts the 5% only for those quarters."
                 : "Turn on each quarter you activated with the issuer. Card Picker counts the 5% only for those, and only in their dates.")
        }
    }

    private func quarterText(_ q: CatalogQuarter) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(q.label).font(.subheadline.weight(.semibold))
            Text(q.text).font(.caption)
            if let by = q.activateBy { Text("Activate by \(Catalog.dateText(by))").font(.caption2).foregroundStyle(.secondary) }
        }
    }

    // MARK: Earning

    private func earnSection(_ card: Card) -> some View {
        let held = model.data.cardsFile.pointValuesCents[card.currency]
        let cents = held ?? model.catalog.currencies[card.currency]?.defaultCents ?? 1
        let label = Format.currency(card.currency, catalog: model.catalog)
        return Section {
            ForEach(Array(Catalog.earnLines(card, pointValueCents: cents, date: today).enumerated()), id: \.offset) { _, line in
                let value = Text("~\(Format.cents(line.centsPerDollar))¢ / $1").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("about \(Format.cents(line.centsPerDollar)) cents per dollar")
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(line.rateText).font(.body.monospacedDigit().weight(.semibold)).frame(minWidth: 40, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.label)
                        if let detail = line.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        if let note = line.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                        if line.verify { Text("Not confirmed with the issuer").font(.caption2).foregroundStyle(Design.Palette.warning) }
                        // At the accessibility sizes a column beside the label leaves it a few letters wide.
                        if typeSize.isAccessibilitySize { value }
                    }
                    if !typeSize.isAccessibilitySize {
                        Spacer(minLength: 4)
                        value
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(card.preferredFor ?? [], id: \.category) { perk in
                Label(Catalog.perkText(perk), systemImage: "star.fill")
                    .font(.callout)
            }
        } header: {
            Text("Earns (\(label), \(Format.cents(cents))¢ each\(held == nil ? ", estimate" : ""))")
        }
    }

    private func pickSection(_ card: Card) -> some View {
        var options = model.data.options(today: today)
        if model.data.cardsFile.pointValuesCents[card.currency] == nil {
            // A currency you don't hold yet counts at the catalog default (the "estimate" above).
            options.pointValuesCents = (options.pointValuesCents ?? [:])
                .merging([card.currency: model.catalog.currencies[card.currency]?.defaultCents ?? 1]) { mine, _ in mine }
        }
        let picks = Catalog.wouldBePickFor(card, in: model.data.cardsFile, options: options, date: today)
        let others = model.data.cardsFile.cards.contains { $0.id != card.id && $0.isEnabled }
        let text = Format.pickText(picks, othersOn: others, held: mine != nil, on: mine?.isEnabled == true)
        return Section {
            Text(text).font(.callout).accessibilityIdentifier("wouldBePick")
        } footer: {
            Text("US purchases, in store (online for online-only categories), today's rules and your point values.")
        }
    }

    // MARK: About

    @ViewBuilder
    private func aboutSections(_ card: Card, _ entry: CatalogEntry) -> some View {
        let unscored = Catalog.unscoredLines(entry, choices: card.catalogChoices, date: today)
        if !unscored.isEmpty {
            Section("Not counted by Card Picker") {
                ForEach(unscored, id: \.self) { Text("• \($0)").font(.callout) }
            }
        }
        if let perks = entry.perks, !perks.isEmpty {
            Section("Perks") {
                ForEach(perks, id: \.self) { Text("• \($0)").font(.callout) }
            }
        }
    }

    // MARK: Your card

    private func yourCard(_ card: Card) -> some View {
        Section {
            LabeledContent("Nickname", value: card.name)
            if let last4 = card.last4 {
                LabeledContent("Ending", value: "••\(last4)").accessibilityIdentifier("cardEnding")
            }
            // With Review or Update showing, those buttons replace Reset.
            if card.catalogEdited == true, entry != nil, !model.data.needsReview(card.id), !Catalog.hasUpdate(card, catalog: model.catalog) {
                LabeledContent("Rules", value: "Edited by you")
                    .accessibilityIdentifier("editedByYou")
                Button("Reset to catalog rules") {
                    model.update { $0.applyCatalog(to: card.id, catalog: model.catalog, choices: card.catalogChoices) }
                }
                .accessibilityIdentifier("resetCard")
            }
            Button("Edit rules") { editing = card }.accessibilityIdentifier("editRules")
            Toggle("Use this card", isOn: Binding(get: { card.isEnabled }, set: { model.setEnabled(card, $0) }))
                .accessibilityIdentifier("useCard")
            if Caps.switches(card, date: today).isEmpty == false {
                CapToggles(cardId: card.id)
            }
            Button("Remove from My cards", role: .destructive) {
                model.remove(card)
                dismiss()
            }
            .accessibilityIdentifier("removeCard")
        } header: { Text("Your card") } footer: {
            if card.catalogEdited == true, entry != nil {
                Text("Reset restores the catalog's rules and keeps your nickname and last digits.")
            }
        }
    }

    // MARK: Source

    private func sourceSection(_ entry: CatalogEntry) -> some View {
        Section {
            if Catalog.isStale(entry, date: today) {
                Label("These rules may be out of date.", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(Design.Palette.warning)
                    .accessibilityIdentifier("staleRules")
            }
            Text(Catalog.sourceText(entry))
                .font(.footnote).foregroundStyle(.secondary)
            if let url = URL(string: entry.source.url) {
                // Opens Safari only when tapped; no in-app web view (PRD Q7).
                Link(destination: url) { Label("Open issuer page", systemImage: "arrow.up.right.square") }
                    .font(.footnote)
                    .accessibilityIdentifier("issuerLink")
            }
        }
    }

    // MARK: Add

    private func addBar(_ entry: CatalogEntry) -> some View {
        // A discontinued card offers its replacement, with that card's default answers.
        let target = Catalog.addTarget(entry, catalog: model.catalog)
        let replaced = target.catalogId != entry.catalogId
        let incomplete = !replaced && answers.contains { key, value in !isComplete(value, entry, option: key) }
        return Button {
            let added = model.addFromCatalog(target, choices: replaced ? nil : complete(answers, entry))
            onAdded?(added)
        } label: {
            Text(replaced ? "Add \(target.card.name) instead" : "Add to My cards").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(incomplete)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityIdentifier("addToMyCards")
    }
}
