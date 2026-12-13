import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import BestCardEngine
import CardPickerCore

@main
struct BestCardPickerApp: App {
    @State private var model = AppModel.shared
    @State private var importer = ImportController()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Set before launch finishes so an alert posted while the app is open still shows.
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        // With Saved place alerts on, CLMonitor delivers saved place events to
        // whichever launch is running, including a background relaunch, which
        // may never build the UI. So sync right away: it starts listening, then
        // arms the saved places and takes the Always service session that keeps
        // fences armed. With alerts off, it does nothing.
        let d = AppModel.shared.data
        Task { await PlaceMonitor.shared.sync(places: d.savedPlaces, enabled: d.savedPlaceAlerts) }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(importer)
                .onOpenURL { url in
                    if url.scheme == "bestcard" {
                        model.showHere = true
                    } else if url.isFileURL {
                        importer.load(from: url)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .openHereRequested)) { _ in
                    model.showHere = true
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.reloadIfReadable()
                        model.rollCapPeriods()   // a new quarter or month clears its cap switches
                        if Shared.defaults.bool(forKey: Shared.pendingHereKey) {
                            Shared.defaults.set(false, forKey: Shared.pendingHereKey)
                            model.showHere = true
                        }
                    } else if phase == .background {
                        model.dismissUndo()   // the Undo buffer lives in memory only (PRD 7.7)
                    }
                }
                .task {
                    let d = model.data
                    await PlaceMonitor.shared.sync(places: d.savedPlaces, enabled: d.savedPlaceAlerts)
                }
        }
    }
}

/// cards.json import from the file importer or the share sheet ("Open in
/// Card Picker"). Validates first, then asks before replacing the rules.
@MainActor
@Observable
final class ImportController {
    var pending: CardsFile?
    var error: String?

    /// A cards.json with every catalog card is about 100 KB, so anything over
    /// this is the wrong file. Checked before reading it into memory.
    static let maxBytes = 2_000_000
    static let tooBig = "That file is too big to be a cards.json. Choose the file Export cards.json made."

    func load(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > Self.maxBytes {
            pending = nil
            error = Self.tooBig
            return
        }
        do {
            let data = try Data(contentsOf: url)
            pending = try CardsValidator.decode(data)
            error = nil
        } catch {
            pending = nil
            self.error = Self.message(for: error)
        }
    }

    /// A file shared straight from another app's share sheet can be gone by
    /// the time Card Picker reads it (iOS cleans up its temporary copy).
    static func message(for error: Error) -> String {
        if let problem = error as? CardsValidator.Problem { return problem.message }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError {
            return "That file is no longer available. Save it to Files first, then use Import cards.json in Settings."
        }
        return error.localizedDescription
    }
}
