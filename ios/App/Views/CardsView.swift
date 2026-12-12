import SwiftUI
import BestCardEngine
import CardPickerCore

/// Where a card screen comes from: one of My cards, or a catalog entry
/// before it is added.
enum CardRoute: Hashable {
    case mine(String)
    case catalog(String)
}

/// The Cards tab (PRD 6.1): My cards, Add a card, Review and Update prompts,
/// and the "cap reached" switches.
struct MyCardsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let cards = model.data.cardsFile.cards
        let updates = model.data.cardsWithUpdates(model.catalog).count
        NavigationStack {
            List {
                if let review = model.data.pendingReview, !review.isEmpty {
                    Section {
                        ForEach(review, id: \.self) { id in
                            if let card = model.data.card(id) {
                                NavigationLink(value: CardRoute.mine(id)) {
                                    Label {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(card.name).font(.subheadline.weight(.semibold))
                                            Text("Your rules differ from the catalog. Review").font(.caption).foregroundStyle(.secondary)
                                        }
                                    } icon: { Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Design.Palette.warning) }
                                }
                                .accessibilityIdentifier("review-\(id)")
                            }
                        }
                    }
                }
                if !cards.isEmpty {
                    Section {
                        ForEach(cards) { card in
                            NavigationLink(value: CardRoute.mine(card.id)) { CardRow(card: card) }
                                .accessibilityIdentifier("card-\(card.id)")
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("Remove", role: .destructive) { withAnimation(Design.Motion.content) { model.remove(card) } }
                                        .accessibilityIdentifier("remove-\(card.id)")
                                    Button(card.isEnabled ? "Turn off" : "Turn on") { withAnimation(Design.Motion.select) { model.setEnabled(card, !card.isEnabled) } }
                                        .tint(.gray)
                                }
                        }
                        .onMove { from, to in model.update { $0.cardsFile.cards.move(fromOffsets: from, toOffset: to) } }
                        addButton
                    } header: {
                        if updates > 0 {
                            Text(updates == 1 ? "1 card has new rules" : "\(updates) cards have new rules")
                                .accessibilityIdentifier("updatesHeader")
                        }
                    } footer: {
                        Text("Card order breaks the last tie. Only a nickname and optional last 4 or 5 digits are stored, never a card number.")
                    }
                    if !model.data.capSwitches(today: Today.string()).isEmpty {
                        Section {
                            CapToggles()
                        } header: { Text("Caps reached") } footer: {
                            Text("Turn a switch on when you reach a cap; the next best card is picked instead. Quarterly and monthly switches turn off when the period ends.")
                        }
                    }
                }
            }
            .overlay {
                if cards.isEmpty {
                    ContentUnavailableView {
                        Label("No cards yet", systemImage: "creditcard")
                    } description: {
                        Text(AppData.addCardsMessage)
                    } actions: {
                        Button("Add a card") { model.showCatalog = true }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .accessibilityIdentifier("addCardEmpty")
                    }
                }
            }
            .navigationTitle("My cards")
            .navigationDestination(for: CardRoute.self) { CardDetailView(route: $0) }
            .toolbar {
                if !cards.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.showCatalog = true } label: { Label("Add a card", systemImage: "plus") }
                        .accessibilityIdentifier("addCard")
                }
            }
            .sheet(isPresented: $model.showCatalog) { CatalogSheet() }
        }
    }

    private var addButton: some View {
        Button { model.showCatalog = true } label: {
            Label("Add a card", systemImage: "plus.circle.fill")
        }
        .accessibilityIdentifier("addCardRow")
    }
}

/// A card in My cards: drawn face, nickname, top earn lines and status.
struct CardRow: View {
    @Environment(AppModel.self) private var model
    let card: Card
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = CardFace.rowLayout(typeSize)
        layout {
            CardFace(art: .of(card, catalog: model.catalog))
                .accessibilityHidden(true)   // the row reads the name once, from the text
            VStack(alignment: .leading, spacing: 3) {
                Text(card.name).font(.headline)
                // Two lines at a glance; in full at the accessibility sizes, where two lines say little.
                Text(Catalog.earnSummary(card, date: Today.string()))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .accessibilityIdentifier("cardEarns")
                let tags = tags
                if !tags.isEmpty {
                    Text(tags.joined(separator: " · ")).font(.caption2.weight(.semibold)).foregroundStyle(Design.Palette.warning)
                }
            }
            // Side by side this pushes the trailing mark to the edge; stacked it would only add a gap.
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if !card.isEnabled { Text("Off").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 2)
    }

    private var tags: [String] {
        var out: [String] = []
        if Catalog.hasUpdate(card, catalog: model.catalog) { out.append("Update") }
        if card.catalogEdited == true, !model.data.needsReview(card.id) { out.append("Edited by you") }
        if card.catalogId == nil { out.append("Custom") }
        return out
    }
}

/// Manual "cap reached" switches: one per cap group, and one per capped rule
/// outside a group (PRD 7.3), listing only switches whose rules apply today.
struct CapToggles: View {
    @Environment(AppModel.self) private var model
    /// Only this card's switches (the card screen); all cards when nil.
    var cardId: String?

    var body: some View {
        let switches = model.data.capSwitches(today: Today.string()).filter { cardId == nil || $0.cardId == cardId }
        if switches.isEmpty { Text("No capped rules.").foregroundStyle(.secondary) }
        ForEach(switches) { sw in
            Toggle(isOn: Binding(
                get: { Caps.isOn(model.data.capState, sw) },
                set: { on in model.update { $0.setCapSwitch(sw, reached: on, today: Today.string()) } })) {
                VStack(alignment: .leading) {
                    Text(title(sw))
                    Text(detail(sw)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("cap-\(sw.cardId)-\(sw.key)")
        }
    }

    private func title(_ sw: CapSwitch) -> String {
        Format.capSwitch(sw, card: model.data.card(sw.cardId), withCard: cardId == nil).title
    }

    private func detail(_ sw: CapSwitch) -> String {
        Format.capSwitch(sw, card: model.data.card(sw.cardId), withCard: cardId == nil).detail
    }
}
