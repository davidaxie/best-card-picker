import SwiftUI
import WidgetKit
import BestCardEngine
import CardPickerCore

/// Lock screen widget: "Which card here?". Shows the latest place-based answer
/// (saved place arrival, nearby pick, Siri) from the App Group snapshot, the
/// same Answer text the app shows. Tapping opens the app's Here sheet.
struct HereEntry: TimelineEntry {
    let date: Date
    let answer: LastAnswer?
    /// No card is on: say "Add your cards" or "Turn a card on" (PRD 6.10).
    var noCardsMessage: String?
    var noCardsShortText: String?
}

struct HereProvider: TimelineProvider {
    /// Answers older than this are treated as stale (you've probably left).
    static let freshFor: TimeInterval = 2 * 60 * 60

    func placeholder(in context: Context) -> HereEntry {
        HereEntry(date: .now, answer: LastAnswer(placeName: "Trader Joe's", cardId: "amex-gold", cardName: "Amex Gold", shortCode: "GOLD",
                                                 rateText: "4x", centsText: "4.0", reason: "4x at US supermarkets", date: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (HereEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HereEntry>) -> Void) {
        let entry = current()
        var entries = [entry]
        if let a = entry.answer {
            // Drop to the "tap to check" state once the answer goes stale.
            entries.append(HereEntry(date: a.date.addingTimeInterval(Self.freshFor), answer: nil, noCardsMessage: entry.noCardsMessage, noCardsShortText: entry.noCardsShortText))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private func current() -> HereEntry {
        let snapshot = SnapshotStore().load()
        let off = snapshot.flatMap { $0.appData.hasEnabledCards ? nil : $0.appData }
        let a = off == nil ? snapshot?.liveAnswer : nil
        let fresh = a.flatMap { Date().timeIntervalSince($0.date) < Self.freshFor ? $0 : nil }
        return HereEntry(date: .now, answer: fresh, noCardsMessage: off?.noCardsMessage, noCardsShortText: off?.noCardsShortText)
    }
}

struct HereWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HereEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            if let a = entry.answer { Text("\(a.cardName) · \(a.rateText)") } else { Text(entry.noCardsShortText ?? "Which card here?") }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if let a = entry.answer {
                    VStack(spacing: 0) {
                        Image(systemName: "creditcard.fill").font(.caption2)
                        // The app's badge text: the short code, else the name's first letters.
                        Text(a.shortCode ?? String(a.cardName.prefix(3)).uppercased())
                            .font(.caption.bold()).minimumScaleFactor(0.6)
                    }
                } else {
                    // No answer yet: the card symbol alone, not a question mark.
                    Image(systemName: "creditcard.fill").font(.title3).widgetAccentable()
                        .accessibilityLabel("Which card here?")
                }
            }
        case .systemSmall:
            smallView
        default:
            if let a = entry.answer {
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.placeName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Text(a.cardName).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(a.rateText) · \(a.centsText)¢ per $").font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Which card here?", systemImage: "creditcard").font(.headline)
                    Text(entry.noCardsMessage ?? "Tap to check").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Home screen: the place on top, then the rate big enough to read at a
    /// glance and the card to swipe to in Wallet.
    @ViewBuilder private var smallView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let a = entry.answer {
                Label(a.placeName, systemImage: "location.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Text(a.rateText)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .contentTransition(.numericText())
                Text(a.cardName).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text("\(a.centsText)¢ per $").font(.caption).foregroundStyle(.secondary)
            } else {
                Image(systemName: "creditcard").font(.title2).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("Which card here?").font(.headline)
                Text(entry.noCardsMessage ?? "Tap to check").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

struct HereWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Shared.widgetKind, provider: HereProvider()) { entry in
            HereWidgetView(entry: entry)
                .widgetURL(Shared.hereURL)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Which card here?")
        .description("The best card for the place you're at.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .systemSmall])
    }
}

/// Control Center (iOS 18+): opens the app's "Which card here?" sheet.
@available(iOS 18.0, *)
struct WhichCardControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Shared.controlKind) {
            ControlWidgetButton(action: OpenHereIntent()) {
                Label("Which card here?", systemImage: "creditcard")
            }
        }
        .displayName("Which card here?")
        .description("Open Card Picker and check this place.")
    }
}

@main
struct BestCardWidgetBundle: WidgetBundle {
    var body: some Widget {
        HereWidget()
        if #available(iOS 18.0, *) {
            WhichCardControl()
        }
    }
}
