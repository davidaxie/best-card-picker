import SwiftUI
import BestCardEngine
import CardPickerCore

/// One tap: pick what you're buying, see the card.
struct GridView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: GridTile?
    @State private var foreign = false
    /// Tap-to-render time, shown only when a UI test launches with
    /// -measureLatency to check the PRD's 200 ms, so it stays out of the
    /// App Store screenshots.
    @State private var tapTime: ContinuousClock.Instant?
    @State private var latencyMs: Int?
    /// Store-name search over the bundled brand list (no location needed).
    @State private var query = ""
    @State private var store: BrandIndex.Hit?
    private let measuring = ProcessInfo.processInfo.arguments.contains("-measureLatency")

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One height for every tile symbol, so the labels under them line up.
    @ScaledMetric(relativeTo: .title2) private var symbolHeight: CGFloat = 28
    /// About a short answer's height, so it replaces the placeholder without moving the grid.
    @ScaledMetric(relativeTo: .body) private var answerHeight: CGFloat = 190

    /// Three narrow tiles a row, or one wide row each at the accessibility
    /// text sizes, where narrow tiles break words mid-word.
    private var columns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 104), spacing: 12)]
    }
    private var tileLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.data.hasEnabledCards {
                    picker
                } else {
                    AddCardsPrompt()
                }
            }
            .navigationTitle("What are you buying?")
            // Inline, like the Map tab: the answer and the grid get the room, and
            // the title can't grow when an answer appears and push the grid down.
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.l) {
                let hits = BrandIndex.shared.search(query)
                if !hits.isEmpty {
                    storeAnswer
                    foreignToggle
                    storeList(hits)
                } else {
                    if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                        Text("\(query) isn't in the store list. Pick what you're buying instead:")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("storeNoMatch")
                    }
                    if let selected, let answer = model.answer(for: selected.context(foreign: foreign)) {
                        AnswerView(answer: answer, placeName: selected.title + (foreign ? " · abroad" : ""))
                            .transition(.arrive(reduceMotion: reduceMotion))
                    } else if selected != nil {
                        ContentUnavailableView("No card accepted", systemImage: "creditcard.trianglebadge.exclamationmark")
                            .transition(.opacity)
                    } else if !typeSize.isAccessibilitySize {
                        // Holds the answer's place, so the first tap doesn't push the grid down.
                        // (At the accessibility sizes it would fill the screen before any answer.)
                        AnswerPlaceholder(title: "Tap what you're buying", minHeight: answerHeight)
                            .transition(.opacity)
                    }
                    // Next to the answer, so flipping it shows the answer change.
                    foreignToggle
                    LazyVGrid(columns: columns, spacing: Design.Space.m) {
                        ForEach(GridTile.all) { tile in
                            tileButton(tile)
                        }
                    }
                }
                if measuring, let latencyMs {
                    Text("\(latencyMs)").font(.caption2).accessibilityIdentifier("answerLatencyMs")
                }
            }
            .padding()
        }
        // On picking a tile, not when typing clears the pick.
        .sensoryFeedback(.selection, trigger: selected) { _, new in new != nil }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Store name, e.g. Trader Joe's")
        .autocorrectionDisabled()
        // The switch changes the answer above it; VoiceOver hears the new one.
        .onChange(of: foreign) {
            if let store { announce(model.answer(for: context(store))) }
            else if let selected { announce(model.answer(for: selected.context(foreign: foreign))) }
        }
        .onChange(of: query) {
            withAnimation(Design.Motion.content) {
                store = nil
                // A category answer under "isn't in the store list" would read as the store's.
                if !query.isEmpty { selected = nil }
            }
        }
        .task(id: selected) {
            // Runs after SwiftUI has committed the update that shows the answer.
            guard measuring, let tapTime else { return }
            await Task.yield()
            latencyMs = Int((ContinuousClock.now - tapTime) / .milliseconds(1))
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showHere = true } label: { Label("Which card here?", systemImage: "location.fill") }
                    .disabled(model.data.offlineMode && model.data.savedPlaces.isEmpty)
            }
        }
    }

    /// A category tile: the symbol in the accent colour, and the tile tinted
    /// and outlined while its answer shows.
    private func tileButton(_ tile: GridTile) -> some View {
        let on = selected == tile
        return Button {
            tapTime = .now
            withAnimation(Design.Motion.content) { selected = tile }
            announce(model.answer(for: tile.context(foreign: foreign)))
        } label: {
            tileLayout {
                Image(systemName: tile.symbol).font(.title2)
                    .foregroundStyle(.tint)
                    .frame(minWidth: typeSize.isAccessibilitySize ? 44 : nil, minHeight: symbolHeight)
                Text(tile.title).font(.subheadline.weight(.medium))
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .center)
            }
            .frame(maxWidth: .infinity, minHeight: 78,
                   alignment: typeSize.isAccessibilitySize ? .leading : .center)
            .padding(.horizontal, typeSize.isAccessibilitySize ? Design.Space.l : Design.Space.xs)
            .background(on ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground),
                        in: RoundedRectangle(Design.Radius.control))
            .overlay {
                RoundedRectangle(Design.Radius.control)
                    .strokeBorder(Color.accentColor, lineWidth: on ? 1.5 : 0)
            }
            .contentShape(RoundedRectangle(Design.Radius.control))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("tile-\(tile.id)")
    }

    private var foreignToggle: some View {
        Toggle(isOn: $foreign.animation(Design.Motion.content)) {
            Label("Paying abroad or in another currency", systemImage: "globe")
        }
        .font(.subheadline)
        .accessibilityIdentifier("foreignToggle")
    }

    /// The tapped store's answer, above the list.
    @ViewBuilder private var storeAnswer: some View {
        if let store, let answer = model.answer(for: context(store)) {
            VStack(alignment: .leading, spacing: Design.Space.s) {
                AnswerView(answer: answer, placeName: store.name + (foreign ? " · abroad" : ""))
                if store.verify {
                    Text("\(store.name) runs several kinds of store; this assumes \(Categories.inSentence(store.category)).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .transition(.arrive(reduceMotion: reduceMotion))
        }
    }

    /// Matching stores, each with its card. Tapping one shows the full answer.
    @ViewBuilder private func storeList(_ hits: [BrandIndex.Hit]) -> some View {
        VStack(spacing: 0) {
            ForEach(hits) { hit in
                Button {
                    // On the next turn of the run loop: changed inside the tap, the
                    // pressed row moved later than the rest and slid over its neighbour.
                    Task { @MainActor in
                        withAnimation(Design.Motion.content) { store = hit }
                    }
                    announce(model.answer(for: context(hit)))
                    // Put the keyboard away so the answer and the list show.
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.name).font(.headline)
                            Text(Categories.label(hit.category)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let answer = model.answer(for: context(hit)) {
                            CardBadge(card: answer.card)
                            Text(answer.rateText).font(.subheadline.monospacedDigit())
                        }
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .background {
                        if store?.id == hit.id {
                            RoundedRectangle(Design.Radius.row)
                                .fill(Color.accentColor.opacity(0.12))
                                .padding(.horizontal, -Design.Space.s)
                        }
                    }
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityAddTraits(store?.id == hit.id ? .isSelected : [])
                .accessibilityIdentifier("store-\(hit.name)")
                Divider()
            }
        }
        Text("Store list from the name-suggestion-index (OpenStreetMap contributors). The bank's merchant code can differ.")
            .font(.caption2).foregroundStyle(.secondary)
    }

    /// The answer appears above the grid while VoiceOver stays on the tile,
    /// so it is read out: "Chase Sapphire Preferred, 3x, 6.0 cents per dollar".
    private func announce(_ answer: Answer?) {
        var text = AttributedString(answer.map { "\($0.card.name), \($0.rateText), \($0.centsText) cents per dollar" } ?? "No card accepted")
        text.accessibilitySpeechAnnouncementPriority = .high   // not cut off by the tapped tile's own speech
        AccessibilityNotification.Announcement(text).post()
    }

    private func context(_ hit: BrandIndex.Hit) -> PurchaseContext {
        PurchaseContext(category: hit.category, merchant: hit.name, channel: .inStore, foreign: foreign ? true : nil)
    }
}

/// The answer's place before the first tap: says what to do, at about the
/// answer's height, so the answer replaces it without moving the grid.
private struct AnswerPlaceholder: View {
    let title: String
    let minHeight: CGFloat
    var body: some View {
        VStack(spacing: Design.Space.s) {
            Image(systemName: "hand.tap").font(.title2).foregroundStyle(.tint)
            Text(title).font(.headline)
            Text("The best of your cards shows here.").font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .padding(Design.Space.l)
        .background(.background.secondary, in: RoundedRectangle(Design.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("answerPlaceholder")
    }
}

struct GridTile: Identifiable, Hashable {
    var id: String
    var title: String
    var symbol: String
    var category: String?
    var merchant: String?

    func context(foreign: Bool) -> PurchaseContext {
        PurchaseContext(category: category, merchant: merchant, channel: .inStore, foreign: foreign ? true : nil)
    }

    static let all: [GridTile] = [
        GridTile(id: "restaurant", title: "Restaurant", symbol: "fork.knife", category: "restaurant"),
        GridTile(id: "us_supermarket", title: "Grocery", symbol: "cart.fill", category: "us_supermarket"),
        GridTile(id: "gas", title: "Gas", symbol: "fuelpump.fill", category: "gas"),
        GridTile(id: "ev_charging", title: "EV charging", symbol: "bolt.car.fill", category: "ev_charging"),
        GridTile(id: "drugstore", title: "Drugstore", symbol: "cross.case.fill", category: "drugstore"),
        GridTile(id: "costco", title: "Costco", symbol: "shippingbox.fill", merchant: "Costco"),
        GridTile(id: "wholesale_club", title: "Warehouse club", symbol: "building.2.fill", category: "wholesale_club"),
        GridTile(id: "hotel_direct", title: "Hotel", symbol: "bed.double.fill", category: "hotel_direct"),
        GridTile(id: "rideshare_transit", title: "Transit / parking", symbol: "tram.fill", category: "rideshare_transit"),
        GridTile(id: "rental_car", title: "Rental car", symbol: "car.fill", category: "rental_car"),
        GridTile(id: "airline_direct", title: "Airline", symbol: "airplane", category: "airline_direct"),
        GridTile(id: "streaming", title: "Streaming", symbol: "play.tv.fill", category: "streaming"),
        GridTile(id: "general", title: "Anything else", symbol: "bag.fill", category: "general"),
    ]
}
