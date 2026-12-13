import CoreLocation
import Foundation
import Observation
import UserNotifications

/// Core Location access. The map, nearby lookups, "Which card here?" and Siri
/// ask for "While Using" only. "Always" is asked only when saved place alerts
/// are turned on: arrival alerts are the one feature that needs location while
/// the app is closed (App Review guidelines 5.1.1 and 5.1.5).
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    private let manager = CLLocationManager()
    @ObservationIgnored private var authWaiters: [CheckedContinuation<CLAuthorizationStatus, Never>] = []
    /// Kept up to date by the delegate, so views change when the user answers
    /// a prompt or changes the setting in the Settings app.
    private(set) var status: CLAuthorizationStatus = .notDetermined
    /// False when Precise Location is off for the app: a fix is then a few
    /// kilometres wide, too rough to tell which store you're in, and iOS
    /// doesn't run saved place alerts.
    private(set) var precise = true
    /// UI tests launched with -approximateLocation see Precise Location off.
    private let forceApproximate = UITestSetup.approximateLocation

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        status = manager.authorizationStatus
        precise = !forceApproximate && manager.accuracyAuthorization == .fullAccuracy
    }

    var canLocate: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    /// The note a screen shows when it can't find you well enough.
    var note: LocationAccess.Note? { LocationAccess.note(status, precise: precise) }

    @discardableResult
    func requestWhenInUse() async -> CLAuthorizationStatus {
        guard status == .notDetermined else { return status }
        return await withCheckedContinuation { c in
            authWaiters.append(c)
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Only for saved place alerts. After its one prompt iOS ignores the
    /// request, so this doesn't wait for an answer: `status` changes if the
    /// user says yes.
    func requestAlways() async {
        if status == .notDetermined { await requestWhenInUse() }
        guard status == .authorizedWhenInUse else { return }
        manager.requestAlwaysAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        let full = manager.accuracyAuthorization == .fullAccuracy
        Task { @MainActor in
            self.status = s
            self.precise = full && !self.forceApproximate
            if s != .notDetermined { self.resumeWaiters(s) }
        }
    }

    private func resumeWaiters(_ s: CLAuthorizationStatus) {
        let waiters = authWaiters
        authWaiters.removeAll()
        waiters.forEach { $0.resume(returning: s) }
    }

    enum LocationError: LocalizedError {
        case notAuthorized, approximate, timedOut
        var errorDescription: String? {
            switch self {
            case .notAuthorized: return "Location is off for Card Picker. Turn it on in Settings, or use the category grid."
            case .approximate: return "Precise Location is off for Card Picker, so it can't tell which store you're in. Turn it on in Settings, or use the category grid."
            case .timedOut: return "Couldn't get your location. Try again, or use the category grid."
            }
        }
    }

    /// One precise fix, using CLLocationUpdate (iOS 17).
    func currentLocation(timeout: Duration = .seconds(10)) async throws -> CLLocation {
        if status == .notDetermined { await requestWhenInUse() }
        guard canLocate else { throw LocationError.notAuthorized }
        // An approximate fix never gets under 200 m: say why now instead of timing out.
        guard precise else { throw LocationError.approximate }
        return try await withThrowingTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if let loc = update.location, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 200 {
                        return loc
                    }
                }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            if let first = try await group.next(), let loc = first { return loc }
            throw LocationError.timedOut
        }
    }
}

/// Which location or notifications note a screen shows. Only saved place
/// alerts need "Always", so "While Using" never gets a note on the Map tab.
enum LocationAccess {
    /// What gets saved place alerts working.
    enum AlertsFix: Equatable {
        /// Never asked, for example after Reset Location & Privacy: ask now.
        case ask
        /// Turned down, or only "While Using" location. iOS asks only once,
        /// but the app's page in the Settings app can change it (its Location
        /// setting offers "Always").
        case openSettings
        /// Screen Time or device management limits location, which the app's
        /// page in the Settings app can't change.
        case restricted
    }

    /// Why the app can't find you well enough to name the store you're in.
    /// "While Using" is enough: only saved place alerts need "Always".
    enum Note: Equatable {
        /// Turned down: only the app's page in the Settings app turns it back on.
        case off
        /// Screen Time or device management limits it; Settings can't change it.
        case restricted
        /// Allowed, but with Precise Location off.
        case approximate

        var opensSettings: Bool { self != .restricted }
    }

    static func note(_ status: CLAuthorizationStatus, precise: Bool) -> Note? {
        switch status {
        case .denied: return .off
        case .restricted: return .restricted
        case .authorizedAlways, .authorizedWhenInUse: return precise ? nil : .approximate
        default: return nil
        }
    }

    /// Saved place alerts are on, but Precise Location is off, so iOS won't run them.
    static func alertsNeedPrecise(_ status: CLAuthorizationStatus, precise: Bool, alertsOn: Bool) -> Bool {
        alertsOn && note(status, precise: precise) == .approximate
    }

    /// Saved place alerts are on, but iOS won't run them with the app closed.
    static func alertsFix(_ status: CLAuthorizationStatus, alertsOn: Bool) -> AlertsFix? {
        guard alertsOn, status != .authorizedAlways else { return nil }
        switch status {
        case .notDetermined: return .ask
        case .restricted: return .restricted
        default: return .openSettings
        }
    }

    /// Saved place alerts are on, but notifications are off, so an arrival
    /// shows nothing. Independent of the location note: both show only when
    /// both are wrong.
    static func notificationsFix(_ status: UNAuthorizationStatus, alertsOn: Bool) -> AlertsFix? {
        guard alertsOn else { return nil }
        switch status {
        case .notDetermined: return .ask
        case .denied: return .openSettings
        default: return nil   // authorized, provisional or ephemeral: alerts show
        }
    }
}
