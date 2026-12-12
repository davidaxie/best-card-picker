import CoreLocation
import Foundation
import WidgetKit
import BestCardEngine
import CardPickerCore

/// Saved places (max 20) as CLMonitor circular conditions of about 100 m.
/// On entry it posts a local notification with the best card. While alerts are
/// on, CLMonitor relaunches the app in the background for events, so `sync`
/// runs at every launch. The data comes from the App Group snapshot because
/// the Documents file is unreadable while the phone is locked.
actor PlaceMonitor {
    static let shared = PlaceMonitor()
    static let monitorName = "BestCardPickerSavedPlaces"
    /// CLMonitor keeps its conditions across launches, and a launch with
    /// alerts off makes no monitor. This is set while places may be armed, so
    /// if the app is killed while turning alerts off, the next launch clears them.
    static let mayBeArmedKey = "savedPlacesMayBeArmed"

    /// Created once. CoreLocation allows only one CLMonitor per name, and
    /// `get()` can be re-entered while the init is suspended, so callers share
    /// one creation task instead of each creating a monitor.
    private var creation: Task<CLMonitor, Never>?
    private var listening = false
    /// iOS 18 and later: CLMonitor's implicit service session only covers
    /// "While Using", so locationd drops the fences when the app goes to the
    /// background. Holding an explicit Always session while alerts are on
    /// keeps them armed. (iOS 17 has no service sessions and needs none.)
    private var alwaysSession: AnyObject?
    /// Syncs suspend at every CLMonitor call, so turning alerts on and
    /// quickly off could otherwise finish in the wrong order and leave places
    /// armed with alerts off.
    private let syncs = JobQueue()
    /// Tests pass their own name and defaults suite, apart from the app's.
    private let name: String
    private let defaultsSuite: String?

    init(name: String = PlaceMonitor.monitorName, defaultsSuite: String? = nil) {
        self.name = name
        self.defaultsSuite = defaultsSuite
    }

    private var defaults: UserDefaults { UserDefaults(suiteName: defaultsSuite) ?? .standard }

    private func get() async -> CLMonitor {
        if let creation { return await creation.value }
        let task = Task { [name] in await CLMonitor(name) }
        creation = task
        return await task.value
    }

    private func start() async {
        guard !listening else { return }
        listening = true
        let m = await get()
        Task {
            do {
                for try await event in await m.events {
                    await self.handle(identifier: event.identifier, state: event.state)
                }
            } catch {
                // Monitoring stopped; it restarts on the next launch.
            }
        }
    }

    /// Make the monitored conditions match the saved places exactly, and
    /// listen for arrivals while alerts are on. Syncs run one at a time, in
    /// the order they were asked for.
    func sync(places: [SavedPlace], enabled: Bool) async {
        await syncs.run { await self.apply(places: places, enabled: enabled) }
    }

    /// With alerts off since launch it makes no CLMonitor: turning alerts off
    /// removed every condition then, so there is nothing to remove, unless a
    /// killed launch left some armed.
    private func apply(places: [SavedPlace], enabled: Bool) async {
        let mayBeArmed = defaults.bool(forKey: Self.mayBeArmedKey)
        guard enabled || creation != nil || mayBeArmed else { return }
        if enabled { await start() }   // before arming: a background relaunch is here for an arrival
        let m = await get()
        let wanted = enabled ? Array(places.prefix(SavedPlace.maxCount)) : []
        if !wanted.isEmpty { defaults.set(true, forKey: Self.mayBeArmedKey) }
        let wantedIds = Set(wanted.map(\.id.uuidString))
        for id in await m.identifiers where !wantedIds.contains(id) {
            await m.remove(id)
        }
        let existing = Set(await m.identifiers)
        for place in wanted where !existing.contains(place.id.uuidString) {
            let condition = CLMonitor.CircularGeographicCondition(
                center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                radius: SavedPlace.radiusMeters)
            await m.add(condition, identifier: place.id.uuidString, assuming: .unsatisfied)
        }
        if wanted.isEmpty { defaults.set(false, forKey: Self.mayBeArmedKey) }
        holdAlwaysSession(enabled && !wanted.isEmpty)
    }

    private func holdAlwaysSession(_ hold: Bool) {
        guard #available(iOS 18.0, *) else { return }
        if hold {
            if alwaysSession == nil { alwaysSession = CLServiceSession(authorization: .always) }
        } else if let session = alwaysSession as? CLServiceSession {
            session.invalidate()
            alwaysSession = nil
        }
    }

    /// Whether this launch made the CLMonitor, which happens once alerts are on.
    var hasMonitor: Bool { creation != nil }

    /// The armed places, read after any sync already asked for, so a read
    /// right after turning alerts on sees every place.
    func monitoredIdentifiers() async -> [String] {
        await syncs.run { await self.identifiers() }
    }

    private func identifiers() async -> [String] {
        guard let creation else { return [] }
        return await creation.value.identifiers
    }

    private func handle(identifier: String, state: CLMonitor.Event.State) async {
        guard state == .satisfied else { return }
        await PlaceArrival.handle(placeId: identifier)
    }
}

/// Runs async jobs one at a time, each after the one added before it. An actor
/// alone doesn't: it lets the next call start while one is suspended.
actor JobQueue {
    private var last: Task<Void, Never>?

    func run<T: Sendable>(_ job: @escaping @Sendable () async -> T) async -> T {
        let previous = last
        let current = Task {
            await previous?.value
            return await job()
        }
        last = Task { _ = await current.value }
        return await current.value
    }
}

/// What happens on arrival at a saved place. Also used by the debug button in
/// Saved places and by tests.
@MainActor
enum PlaceArrival {
    static func handle(placeId: String) async {
        let model = AppModel.shared
        let data = model.data
        guard data.savedPlaceAlerts,
              let place = data.savedPlaces.first(where: { $0.id.uuidString == placeId }),
              let answer = data.answer(for: place.context) else { return }
        model.record(answer, placeName: place.name)
        await Notifications.postArrival(placeName: place.name, answer: answer, placeId: placeId)
    }
}
