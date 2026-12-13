import Foundation
import MapKit
import Observation
import UIKit
import WidgetKit
import BestCardEngine
import CardPickerCore

/// Owns the app's data. Every change goes through `update`, which saves the
/// Documents file, refreshes the App Group snapshot (for the widget, the intent
/// and background alerts), reloads widgets and re-syncs saved place monitoring.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var data: AppData
    /// True when the Documents file exists but could not be read, which
    /// happens when iOS relaunches the app in the background while the phone
    /// is locked (complete file protection). The snapshot is used instead and
    /// nothing is saved until the file is readable again.
    private(set) var readOnly = false
    private(set) var lastAnswer: LastAnswer?
    var saveError: String?
    /// Said once when the Documents file was found damaged and the
    /// snapshot's copy took its place (or nothing could).
    var dataNotice: String?
    /// The saved data is in a form this build can't read, such as a newer
    /// version's: the snapshot is left as it is too, for that version.
    private var keepsSnapshot = false
    var showHere = false

    enum Tab: String, Hashable { case map, pick, cards, settings }
    /// The app opens on the Map, its first tab.
    var selectedTab: Tab = .map
    /// The catalog search sheet (Cards > Add a card).
    var showCatalog = false
    /// The bundled data/catalog.json.
    let catalog: CatalogFile
    /// "Removed Amex Gold. Undo", shown for about 8 seconds (PRD 6.6). Held in
    /// memory only and dropped when the app goes to the background.
    private(set) var undoOffer: UndoOffer?

    let store: DocumentStore
    let snapshots: SnapshotStore
    private var protectedDataObserver: NSObjectProtocol?
    /// Arms or clears the saved places in CLMonitor. Tests swap it out.
    @ObservationIgnored var syncPlaceMonitor: @MainActor (_ places: [SavedPlace], _ enabled: Bool) -> Void = { places, enabled in
        Task { await PlaceMonitor.shared.sync(places: places, enabled: enabled) }
    }

    init(store: DocumentStore? = nil, snapshots: SnapshotStore? = nil, catalog: CatalogFile? = nil) {
        let arguments = ProcessInfo.processInfo.arguments
        let testing = arguments.contains("-uiTesting")
        if testing {
            let folder = UITestSetup.storeName.map { "uitest-store-\($0)" } ?? "uitest-\(UUID().uuidString)"
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(folder)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.store = store ?? DocumentStore(directory: dir)
            self.snapshots = snapshots ?? SnapshotStore(directory: dir)
        } else {
            self.store = store ?? DocumentStore()
            self.snapshots = snapshots ?? SnapshotStore()
        }
        self.catalog = catalog ?? (testing ? UITestSetup.catalog(arguments) : nil) ?? CatalogFile.bundled ?? CatalogFile()
        let snapshot = self.snapshots.load()
        lastAnswer = snapshot?.lastAnswer
        let firstLaunch = !FileManager.default.fileExists(atPath: self.store.url.path)
        let loaded = Self.loadInitial(store: self.store, snapshots: self.snapshots, copy: snapshot?.appData)
        data = loaded.data
        readOnly = loaded.readOnly
        dataNotice = loaded.notice
        saveError = loaded.problem
        keepsSnapshot = loaded.keepsSnapshot
        if testing {
            UITestSetup.apply(arguments, to: &data)
            if let tab = UITestSetup.startTab { selectedTab = tab }
        }
        let migrated = data.migrate(catalog: self.catalog)
        let rolled = Self.rollCapPeriods(in: &data)
        if readOnly {
            protectedDataObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadAfterUnlock() }
            }
        } else if firstLaunch || migrated || rolled || loaded.restored {
            // First launch writes the empty defaults, a restore its copy; later ones save the catalog links.
            persist()
        }
        // A fresh install starts empty with the catalog search open (PRD Q2).
        if firstLaunch, data.cardsFile.cards.isEmpty {
            selectedTab = .cards
            showCatalog = true
        }
    }

    struct Loaded {
        var data: AppData
        /// The Documents file isn't saved over: it can't be read now, or can't be replaced.
        var readOnly = false
        /// A damaged file was moved aside and `data` replaces it: save it.
        var restored = false
        /// What the user is told while nothing is saved.
        var problem: String?
        var keepsSnapshot = false
        var notice: String?
    }

    static let restoredNotice = "Card Picker's saved data was damaged, so it restored the copy it keeps for the widget. If anything is missing, import your cards.json in Settings."
    static let restartedNotice = "Card Picker's saved data was damaged and there was no copy to restore, so it started empty. Add your cards again, or import your cards.json in Settings."
    static let cantRead = "Card Picker can't read its saved data, so changes aren't saved. Export your cards.json, then use Clear all data."
    static let cantReadNewer = "Card Picker can't read its saved data, which may be from a newer version, so changes aren't saved. Update Card Picker in the App Store."

    /// `copy` is the snapshot's, the one written with every save.
    static func loadInitial(store: DocumentStore, snapshots: SnapshotStore, copy: AppData?) -> Loaded {
        do {
            return Loaded(data: try store.read() ?? .defaults())
        } catch DocumentStore.LoadError.damaged {
            return replaceDamaged(store: store, snapshots: snapshots, copy: copy)
        } catch DocumentStore.LoadError.unsupported {
            return Loaded(data: copy ?? .defaults(), readOnly: true, problem: cantReadNewer, keepsSnapshot: true)
        } catch {
            // Locked: a background relaunch for an arrival. Read after unlock.
            return Loaded(data: copy ?? .defaults(), readOnly: true)
        }
    }

    /// A damaged file is moved aside, never deleted, and the snapshot's copy
    /// takes its place. A snapshot that won't load is damaged too (the
    /// Documents file was readable, so the phone isn't locked): it is moved
    /// aside before starting empty. Whatever can't be moved is left alone and
    /// nothing is saved over it.
    private static func replaceDamaged(store: DocumentStore, snapshots: SnapshotStore, copy: AppData?) -> Loaded {
        // A newer version's copy would be saved without what that version added.
        let copy = copy.flatMap { $0.schema <= AppData.currentSchema ? $0 : nil }
        if copy == nil, snapshots.exists, (try? snapshots.setAside()) == nil {
            return Loaded(data: .defaults(), readOnly: true, problem: cantRead, keepsSnapshot: true)
        }
        guard (try? store.setAside()) != nil else {
            return Loaded(data: copy ?? .defaults(), readOnly: true, problem: cantRead)
        }
        return Loaded(data: copy ?? .defaults(), restored: true, notice: copy == nil ? restartedNotice : restoredNotice)
    }

    /// The app is in front, so the phone is unlocked: read a file that was
    /// unreadable at launch (the unlock notice may have come before the
    /// observer was added). Still unreadable means something else is wrong.
    func reloadIfReadable() {
        reloadAfterUnlock()
        if readOnly, saveError == nil, UIApplication.shared.isProtectedDataAvailable {
            saveError = Self.cantRead
        }
    }

    private func reloadAfterUnlock() {
        guard readOnly else { return }
        var d: AppData
        do {
            guard let read = try store.read() else { return }
            d = read
        } catch DocumentStore.LoadError.damaged {
            // Unreadable at launch because the phone was locked; damaged now
            // that it isn't. The snapshot holds this session's changes too.
            let loaded = Self.replaceDamaged(store: store, snapshots: snapshots, copy: snapshots.load()?.appData)
            saveError = loaded.problem
            keepsSnapshot = loaded.keepsSnapshot
            guard loaded.restored else { return }
            data = loaded.data
            dataNotice = loaded.notice
            readOnly = false
            persist()
            return
        } catch DocumentStore.LoadError.unsupported {
            saveError = Self.cantReadNewer
            keepsSnapshot = true
            return
        } catch {
            return   // still locked
        }
        let migrated = d.migrate(catalog: catalog)
        let changed = Self.rollCapPeriods(in: &d) || migrated
        data = d
        readOnly = false
        saveError = nil
        if changed {
            persist()
        } else {
            writeSnapshot()
            // A background relaunch before the first unlock read alerts as off;
            // now that the real data is here, start listening if they are on.
            syncPlaceMonitor(data.savedPlaces, data.savedPlaceAlerts)
        }
    }

    /// Quarterly and monthly cap switches clear in a new period. Run at launch
    /// and whenever the app comes to the front.
    @discardableResult
    private static func rollCapPeriods(in d: inout AppData) -> Bool {
        let before = d.capState
        d.rollCaps(today: Today.string())
        return d.capState != before
    }

    func rollCapPeriods() {
        var d = data
        if Self.rollCapPeriods(in: &d) { update { $0 = d } }
    }

    // MARK: Changes

    func update(_ change: (inout AppData) -> Void) {
        var copy = data
        change(&copy)
        guard copy != data else { return }
        data = copy
        persist()
    }

    private func persist() {
        if !readOnly {
            do {
                try store.save(data)
                saveError = nil
            } catch {
                saveError = "Could not save: \(error.localizedDescription)"
            }
        }
        writeSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
        syncPlaceMonitor(data.savedPlaces, data.savedPlaceAlerts)
    }

    private func writeSnapshot() {
        guard !keepsSnapshot else { return }
        try? snapshots.save(SharedSnapshot(appData: data, lastAnswer: lastAnswer))
    }

    /// Remember a place-based answer so the lock screen widget shows it.
    func record(_ answer: Answer, placeName: String) {
        lastAnswer = answer.lastAnswer(placeName: placeName)
        writeSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Answers

    func answer(for context: PurchaseContext, likely: Bool = false) -> Answer? {
        data.answer(for: context, likely: likely)
    }

    // MARK: My cards, with Undo

    @discardableResult
    func addFromCatalog(_ entry: CatalogEntry, choices: [String: [String]]?) -> AddedCard {
        var added: AddedCard?
        update { added = $0.add(entry, choices: choices, catalog: catalog, today: Today.string()) }
        guard let added else { preconditionFailure("add always returns a card") }
        offerUndo("Added \(entry.card.name).") { $0.undoAdd(added) }
        return added
    }

    /// "Just got this card?" Done: saves the nickname, last digits and point
    /// values, then turns off or removes the card it replaces. Changes nothing
    /// and returns false when the added card is gone (undone meanwhile).
    @discardableResult
    func finishAdding(_ id: String, nickname: String, lastDigits: String?, pointValues: [String: Double], replaces: String?, removeOld: Bool) -> Bool {
        guard data.card(id) != nil else { return false }
        let values = pointValues.filter { $0.value.isFinite && $0.value >= 0 }
        update { d in
            if let i = d.cardsFile.cards.firstIndex(where: { $0.id == id }) {
                if !nickname.isEmpty { d.cardsFile.cards[i].name = nickname }
                d.cardsFile.cards[i].last4 = lastDigits
            }
            for (c, v) in values { d.cardsFile.pointValuesCents[c] = v }
        }
        if let old = replaces.flatMap(data.card) {
            if removeOld { remove(old) } else if old.isEnabled { setEnabled(old, false) }
        }
        return true
    }

    func remove(_ ids: [String], message: String) {
        var removed = RemovedCards()
        update { removed = $0.removeCards(ids) }
        guard !removed.items.isEmpty else { return }
        offerUndo(message) { $0.restore(removed) }
    }

    func remove(_ card: Card) { remove([card.id], message: "Removed \(card.name).") }

    func setEnabled(_ card: Card, _ on: Bool) {
        update { $0.setEnabled(card.id, on) }
        offerUndo(on ? "Turned on \(card.name)." : "Turned off \(card.name).") { $0.setEnabled(card.id, !on) }
    }

    /// Settings > Remove all cards (it replaced "Reset cards to defaults").
    func removeAllCards() {
        remove(data.cardsFile.cards.map(\.id), message: "Removed all cards.")
    }

    // MARK: Undo

    struct UndoOffer: Identifiable {
        let id = UUID()
        let message: String
        let undo: @MainActor (inout AppData) -> Void
    }

    func offerUndo(_ message: String, _ undo: @escaping @MainActor (inout AppData) -> Void) {
        undoOffer = UndoOffer(message: message, undo: undo)
        UIAccessibility.post(notification: .announcement, argument: "\(message) Undo is available.")
    }

    func undo() {
        guard let offer = undoOffer else { return }
        undoOffer = nil
        update(offer.undo)
    }

    /// Ends the offer; with an id, only if that offer is still the current one.
    func dismissUndo(_ id: UUID? = nil) {
        if id == nil || undoOffer?.id == id { undoOffer = nil }
    }

    // MARK: Import, export

    /// Replace the card rules with an imported cards.json, linking cards to the
    /// catalog. Cap toggles and Review flags are kept for card ids that still exist.
    /// A pending Undo ends: it belongs to the cards the import replaced.
    func importCards(_ file: CardsFile) {
        let catalog = self.catalog
        dismissUndo()
        update { d in
            d.cardsFile = file
            let ids = Set(file.cards.map(\.id))
            d.capState = d.capState.filter { ids.contains($0.key) }
            let review = (d.pendingReview ?? []).filter(ids.contains)
            d.pendingReview = review.isEmpty ? nil : review
            d.migrate(catalog: catalog)
        }
    }

    func exportCardsData() throws -> Data {
        try JSONCoding.exportCards(data.cardsFile)
    }

    /// "Clear all data": wipes the Documents file, the snapshot, saved places,
    /// per-place categories, cap toggles and pending notifications.
    func clearAllData() {
        store.delete()
        store.deleteKept()
        snapshots.delete()
        snapshots.deleteKept()
        lastAnswer = nil
        undoOffer = nil
        data = .defaults()
        readOnly = false
        keepsSnapshot = false
        dataNotice = nil
        persist()
        Notifications.removeAll()
    }
}

/// Launch arguments for UI tests (only read with -uiTesting).
enum UITestSetup {
    /// -fixtureCards starts with David's six cards instead of an empty fresh
    /// install, already linked to the shipped catalog (as on a phone that ran
    /// an earlier build), so a -catalogBump catalog offers an update;
    /// -olderRules gives Blue Cash Everyday its pre-catalog gas_ev rule first,
    /// so linking asks for Review; -catalogPointValues values each currency at
    /// the catalog's default, as adding the cards on a fresh install does,
    /// instead of the fixture's own values; -offline turns on Offline mode;
    /// -savedPlaces saves three stores in Portland's Hollywood District, a
    /// public shopping area where ios/scripts/screenshots.sh puts the simulator;
    /// -manyCards adds the first 24 catalog cards; -longNames gives every card
    /// and saved place a long name, for layout checks (ios/scripts/audit.sh).
    static func apply(_ arguments: [String], to data: inout AppData) {
        if arguments.contains("-fixtureCards") { data = .fixture() }
        if arguments.contains("-olderRules"), let i = data.cardsFile.cards.firstIndex(where: { $0.id == "amex-blue-cash-everyday" }) {
            for j in data.cardsFile.cards[i].rules.indices where data.cardsFile.cards[i].rules[j].category == "gas" {
                data.cardsFile.cards[i].rules[j].category = "gas_ev"
            }
        }
        if arguments.contains("-fixtureCards") { data.migrate(catalog: CatalogFile.bundled) }
        if arguments.contains("-catalogPointValues") {
            for currency in Array(data.cardsFile.pointValuesCents.keys) {
                data.cardsFile.pointValuesCents[currency] = CatalogFile.bundled?.currencies[currency]?.defaultCents ?? 1
            }
        }
        if arguments.contains("-offline") { data.offlineMode = true }
        if arguments.contains("-savedPlaces") { data.savedPlaces = savedPlaces }
        if arguments.contains("-manyCards"), let catalog = CatalogFile.bundled {
            for entry in catalog.cards.prefix(24) { _ = data.add(entry, choices: nil, catalog: catalog, today: Today.string()) }
        }
        if arguments.contains("-longNames") {
            for i in data.cardsFile.cards.indices { data.cardsFile.cards[i].name += " for groceries, gas and travel" }
            for i in data.savedPlaces.indices { data.savedPlaces[i].name = "Hollywood District \(data.savedPlaces[i].name) & Neighborhood Market" }
        }
    }

    private static let savedPlaces = [
        SavedPlace(name: "Trader Joe's", latitude: 45.53451, longitude: -122.62081, category: "us_supermarket"),
        SavedPlace(name: "76", latitude: 45.53404, longitude: -122.62013, category: "gas"),
        SavedPlace(name: "Lecare Pharmacy", latitude: 45.53481, longitude: -122.62058, category: "drugstore"),
    ]

    // Failures to test, read only with -uiTesting.

    /// -approximateLocation: Precise Location reads as off.
    static let approximateLocation = flag("-approximateLocation")
    /// -mapKitError N: every Apple Maps lookup fails with MKError code N
    /// (4 is how MapKit says it found no places).
    static let mapKitError = value("-mapKitError").flatMap { UInt($0) }.flatMap(MKError.Code.init(rawValue:))
    /// -notificationsDenied: notifications read as turned off.
    static let notificationsDenied = flag("-notificationsDenied")
    /// -store NAME: one data folder across launches, so a test can kill the
    /// app and launch it again on the same data.
    static let storeName = value("-store")
    /// -startTab pick|map|cards|settings: opens on that tab instead of the
    /// Map, so tests of other tabs start there without the Map's location
    /// prompt. A fresh install still opens on Cards.
    static let startTab = value("-startTab").flatMap(AppModel.Tab.init(rawValue:))

    private static var testArguments: [String]? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-uiTesting") ? arguments : nil
    }

    private static func flag(_ name: String) -> Bool {
        testArguments?.contains(name) ?? false
    }

    private static func value(_ name: String) -> String? {
        guard let arguments = testArguments, let i = arguments.firstIndex(of: name), arguments.indices.contains(i + 1) else { return nil }
        return arguments[i + 1]
    }

    /// -catalogBump <catalogId>: a test catalog where that card has a newer
    /// revision paying 1 more on its first rule, for the Update flow.
    static func catalog(_ arguments: [String]) -> CatalogFile? {
        guard let flag = arguments.firstIndex(of: "-catalogBump"), arguments.indices.contains(flag + 1),
              var catalog = CatalogFile.bundled,
              let i = catalog.cards.firstIndex(where: { $0.catalogId == arguments[flag + 1] }),
              !catalog.cards[i].card.rules.isEmpty else { return nil }
        catalog.cards[i].revision += 1
        catalog.cards[i].card.rules[0].rate += 1
        return catalog
    }
}
