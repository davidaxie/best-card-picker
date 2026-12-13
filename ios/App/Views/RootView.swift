import CoreLocation
import SwiftUI
import BestCardEngine
import CardPickerCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(ImportController.self) private var importer
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        @Bindable var importer = importer
        TabView(selection: $model.selectedTab) {
            GridView()
                .tabItem { Label("Pick", systemImage: "square.grid.2x2.fill") }
                .tag(AppModel.Tab.pick)
            NearbyView()
                .tabItem { Label("Map", systemImage: "map.fill") }
                .tag(AppModel.Tab.map)
            MyCardsView()
                .tabItem { Label("Cards", systemImage: "creditcard.fill") }
                .tag(AppModel.Tab.cards)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppModel.Tab.settings)
        }
        .overlay(alignment: .bottom) {
            if let offer = model.undoOffer {
                UndoBanner(offer: offer)
                    .padding(.horizontal)
                    .padding(.bottom, 56)   // above the tab bar
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .task(id: UndoTimer(offer: offer.id, voiceOver: voiceOver)) {
                        await UndoBanner.expire(after: UndoBanner.lifetime(voiceOver: voiceOver)) { model.dismissUndo(offer.id) }
                    }
            }
        }
        .animation(Design.Motion.content, value: model.undoOffer?.id)
        // Shake to undo works for the same offer, and only while it lasts.
        .onChange(of: model.undoOffer?.id) { _, id in
            undoManager?.removeAllActions(withTarget: model)
            guard let id, let offer = model.undoOffer, offer.id == id else { return }
            undoManager?.registerUndo(withTarget: model) { target in
                MainActor.assumeIsolated { target.undo() }
            }
            undoManager?.setActionName(offer.message)
        }
        .sheet(isPresented: $model.showHere) { HereSheet() }
        .alert("Import cards.json?", isPresented: Binding(get: { importer.pending != nil }, set: { if !$0 { importer.pending = nil } })) {
            Button("Replace my cards", role: .destructive) {
                if let file = importer.pending { model.importCards(file) }
                importer.pending = nil
            }
            Button("Cancel", role: .cancel) { importer.pending = nil }
        } message: {
            if let f = importer.pending {
                Text("\(f.cards.count == 1 ? "1 card" : "\(f.cards.count) cards"). This replaces your current card rules.")
            }
        }
        .alert("Couldn't import", isPresented: Binding(get: { importer.error != nil }, set: { if !$0 { importer.error = nil } })) {
            Button("OK", role: .cancel) { importer.error = nil }
        } message: {
            Text(importer.error ?? "")
        }
        .alert("Saved data was damaged", isPresented: Binding(get: { model.dataNotice != nil }, set: { if !$0 { model.dataNotice = nil } })) {
            Button("OK", role: .cancel) { model.dataNotice = nil }
        } message: {
            Text(model.dataNotice ?? "")
        }
    }
}

/// Restarts the banner's timer when the offer changes or VoiceOver turns on or off.
private struct UndoTimer: Hashable {
    let offer: UUID
    let voiceOver: Bool
}

/// "Removed Amex Gold. Undo" for about 8 seconds (PRD 6.6).
struct UndoBanner: View {
    @Environment(AppModel.self) private var model
    let offer: AppModel.UndoOffer

    /// How long the banner stays. With VoiceOver on it stays until the next
    /// change replaces it or the user dismisses it (two-finger scrub): finding
    /// Undo by swiping takes longer than 8 seconds.
    static func lifetime(voiceOver: Bool) -> Duration? {
        voiceOver ? nil : .seconds(8)
    }

    /// Waits `lifetime`, then dismisses. A cancelled wait (VoiceOver turned
    /// on, a new offer) leaves the banner alone.
    static func expire(after lifetime: Duration?, dismiss: () -> Void) async {
        guard let lifetime else { return }
        do { try await Task.sleep(for: lifetime) } catch { return }
        dismiss()
    }

    var body: some View {
        HStack(spacing: Design.Space.m) {
            // No line limit: a long card name at a large text size wraps instead of being cut off.
            Text(offer.message).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("undoMessage")
            Spacer(minLength: Design.Space.s)
            Button("Undo") { withAnimation(Design.Motion.content) { model.undo() } }
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .frame(minHeight: 44)   // a full-size target in a short banner
                .contentShape(Rectangle())
                .accessibilityIdentifier("undoButton")
        }
        .padding(.horizontal, Design.Space.l).padding(.vertical, Design.Space.m)
        .background(.regularMaterial, in: RoundedRectangle(Design.Radius.control))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { model.dismissUndo(offer.id) }
        .accessibilityIdentifier("undoBanner")
    }
}

/// What the Pick tab and the Here sheet show with no card on (PRD 6.10):
/// add a card, or, when every card is turned off, go turn one on.
struct AddCardsPrompt: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let empty = model.data.cardsFile.cards.isEmpty
        ContentUnavailableView {
            Label(empty ? "No cards yet" : "All cards off", systemImage: "creditcard")
        } description: {
            Text(model.data.noCardsMessage)
        } actions: {
            if empty {
                Button("Add a card") { open(catalog: true) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityIdentifier("addCardsPrompt")
            } else {
                Button("Open My cards") { open(catalog: false) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityIdentifier("openMyCards")
            }
        }
    }

    private func open(catalog: Bool) {
        model.showHere = false
        model.selectedTab = .cards
        model.showCatalog = catalog
    }
}

/// The answer, as every screen shows it.
struct AnswerView: View {
    let answer: Answer
    var placeName: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.s) {
            if let placeName {
                Text(placeName).font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("answerPlace")
            }
            typeSize.badgeLayout {
                CardBadge(card: answer.card)
                    .accessibilityHidden(true)   // the name follows
                Text(answer.card.name)
                    .font(.title2.bold())
                    .accessibilityIdentifier("answerCardName")
            }
            if let last4 = answer.card.last4 {
                Text("ending \(last4)").font(.caption).foregroundStyle(.secondary)
            }
            Text("\(answer.rateText) · \(answer.centsText) cents per dollar")
                .font(.title3.weight(.semibold))
                .accessibilityIdentifier("answerValue")
            Text(answer.reasonLine)
                .font(.callout)
                .accessibilityIdentifier("answerReason")
            if let runner = answer.runnerUpLine {
                Text(runner).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(answer.recommendation.warnings, id: \.message) { w in
                Label(w.message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Design.Palette.warning)
            }
            Text("Open Wallet and swipe to this card.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Design.Space.l)
        .background(.background.secondary, in: RoundedRectangle(Design.Radius.card))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("answer")
    }
}

extension DynamicTypeSize {
    /// A card badge beside its name, or above it at the accessibility text
    /// sizes, where side by side leaves the name one word per line.
    var badgeLayout: AnyLayout {
        isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Design.Space.s))
    }
}

struct CardBadge: View {
    let card: Card
    var body: some View {
        Text(card.shortCode ?? String(card.name.prefix(3)).uppercased())
            .font(.caption.bold().monospaced())
            .padding(.horizontal, 6).padding(.vertical, 3)
            .foregroundStyle(Color.badgeText(onHex: card.color))
            // A card without a colour (a custom card) gets the app's navy in light and
            // dark alike: the lighter dark-mode accent is too pale for white letters.
            .background(Color(hex: card.color) ?? Color(hex: "#1A4C8B")!, in: RoundedRectangle(Design.Radius.badge))
            // VoiceOver hears the card, not "G, O, L, D".
            .accessibilityLabel(card.name)
    }
}

extension Color {
    init?(hex: String?) {
        guard let (r, g, b) = Self.rgb(hex) else { return nil }
        self.init(red: r, green: g, blue: b)
    }

    /// White on dark badge colours, black on light ones (silver, gold, light
    /// orange), whichever has more contrast. No colour means the accent badge.
    static func badgeText(onHex hex: String?) -> Color {
        guard let (r, g, b) = rgb(hex) else { return .white }
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        // Contrast with white is 1.05 / (L + 0.05) and with black (L + 0.05) / 0.05.
        return 1.05 / (luminance + 0.05) >= (luminance + 0.05) / 0.05 ? .white : .black
    }

    private static func rgb(_ hex: String?) -> (Double, Double, Double)? {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

/// "Which card here?" inside the app (widget tap, Control Center).
struct HereSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var result: HereResolver.Result?

    var body: some View {
        NavigationStack {
            Group {
                if !model.data.hasEnabledCards {
                    AddCardsPrompt()
                } else if let result {
                    ScrollView {
                        if let answer = result.answer {
                            AnswerView(answer: answer, placeName: result.placeName).padding()
                        } else {
                            ContentUnavailableView {
                                Label("No answer", systemImage: "location.slash")
                            } description: {
                                Text(result.message)
                            } actions: {
                                // Only the Settings app can turn location (or Precise Location) back on.
                                if LocationService.shared.note?.opensSettings == true,
                                   let url = URL(string: UIApplication.openSettingsURLString) {
                                    Button("Open Settings") { openURL(url) }
                                        .buttonStyle(.borderedProminent).controlSize(.large)
                                        .accessibilityIdentifier("hereOpenSettings")
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("Checking where you are…")
                }
            }
            .navigationTitle("Which card here?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            guard model.data.hasEnabledCards else { return }
            result = await HereResolver.resolve(model: model)
        }
        .presentationDetents([.medium, .large])
    }
}
