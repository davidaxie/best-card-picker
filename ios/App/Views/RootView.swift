import SwiftUI
import BestCardEngine
import CardPickerCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(ImportController.self) private var importer
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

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
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: UndoTimer(offer: offer.id, voiceOver: voiceOver)) {
                        await UndoBanner.expire(after: UndoBanner.lifetime(voiceOver: voiceOver)) { model.dismissUndo(offer.id) }
                    }
            }
        }
        .animation(.default, value: model.undoOffer?.id)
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
        HStack(spacing: 12) {
            // No line limit: a long card name at a large text size wraps instead of being cut off.
            Text(offer.message).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("undoMessage")
            Spacer(minLength: 8)
            Button("Undo") { model.undo() }
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .accessibilityIdentifier("undoButton")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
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
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("addCardsPrompt")
            } else {
                Button("Open My cards") { open(catalog: false) }
                    .buttonStyle(.borderedProminent)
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
        VStack(alignment: .leading, spacing: 8) {
            if let placeName {
                Text(placeName).font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("answerPlace")
            }
            typeSize.badgeLayout {
                CardBadge(card: answer.card)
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
                    .foregroundStyle(.orange)
            }
            Text("Open Wallet and swipe to this card.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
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
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
    }
}

struct CardBadge: View {
    let card: Card
    var body: some View {
        Text(card.shortCode ?? String(card.name.prefix(3)).uppercased())
            .font(.caption.bold().monospaced())
            .padding(.horizontal, 6).padding(.vertical, 3)
            .foregroundStyle(.white)
            .background(Color(hex: card.color) ?? .accentColor, in: RoundedRectangle(cornerRadius: 5))
    }
}

extension Color {
    init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// "Which card here?" inside the app (widget tap, Control Center).
struct HereSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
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
                            ContentUnavailableView("No answer", systemImage: "location.slash", description: Text(result.message))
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
