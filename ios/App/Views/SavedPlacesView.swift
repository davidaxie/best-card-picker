import CoreLocation
import SwiftUI
import UserNotifications
import BestCardEngine
import CardPickerCore

/// Up to 20 saved stores, shown under the map. With alerts on, arriving at
/// one posts a notification.
struct SavedPlacesSection: View {
    @Environment(AppModel.self) private var model
    @State private var monitored: [String] = []

    var body: some View {
        Section {
            AlertsToggle()
            if model.data.savedPlaces.isEmpty {
                Text("Tap a store above and save it, or use + to save the spot you're standing in.").foregroundStyle(.secondary)
            }
            ForEach(model.data.savedPlaces) { place in
                let answer = model.data.answer(for: place.context)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "star.circle.fill").foregroundStyle(.orange)
                        Text(place.name).font(.headline)
                        Spacer()
                        if monitored.contains(place.id.uuidString) {
                            Image(systemName: "bell.fill").font(.caption).foregroundStyle(Design.Palette.positive)
                                .accessibilityLabel("Monitored")
                        }
                    }
                    Text(Categories.label(place.category)).font(.caption).foregroundStyle(.secondary)
                    if let answer {
                        Text(answer.notificationText(placeName: place.name)).font(.subheadline)
                    } else {
                        Text(model.data.noAnswerText(at: place.name)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                // One element for UI tests to find; VoiceOver still reads each line.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("saved-\(place.name)")
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        withAnimation(Design.Motion.content) {
                            model.update { $0.savedPlaces.removeAll { $0.id == place.id } }
                        }
                    }
                    // With alerts off an arrival posts nothing, so there is nothing to test.
                    if model.data.savedPlaceAlerts {
                        Button("Test alert") { Task { await PlaceArrival.handle(placeId: place.id.uuidString) } }
                            .tint(.blue)
                    }
                }
            }
        } header: {
            Text("Saved places · \(model.data.savedPlaces.count) of \(SavedPlace.maxCount)")
        } footer: {
            Text("Alerts use \"Always\" location and Background App Refresh. iOS monitors at most 20 places.")
        }
        .task(id: "\(model.data.savedPlaces.map(\.id))-\(model.data.savedPlaceAlerts)") {
            // The change's sync is queued from a Task of its own; give it time
            // to get in line. The read then waits for it to finish.
            try? await Task.sleep(for: .milliseconds(300))
            monitored = await PlaceMonitor.shared.monitoredIdentifiers()
        }
    }
}

struct AlertsToggle: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// Read when the switch appears and each time the app comes back to the
    /// front, for example from the Settings app. Nil until then.
    @State private var notifications: UNAuthorizationStatus?

    var body: some View {
        let alertsOn = model.data.savedPlaceAlerts
        VStack(alignment: .leading) {
            Toggle("Saved place alerts", isOn: Binding(
                get: { model.data.savedPlaceAlerts },
                set: { on in Task { await set(on) } }))
            .accessibilityIdentifier("alertsToggle")
            if let fix = LocationAccess.alertsFix(LocationService.shared.status, alertsOn: alertsOn) {
                if fix == .restricted {
                    Text("Location is restricted on this iPhone, for example by Screen Time, so arrival alerts can't work.")
                        .font(.footnote).foregroundStyle(Design.Palette.warning)
                } else {
                    note("Arrival alerts need \"Always\" location to work while Card Picker is closed.",
                         button: fix == .ask ? "Allow location" : "Open Settings", id: "alertsLocationFix") {
                        apply(fix, settings: UIApplication.openSettingsURLString) { await LocationService.shared.requestAlways() }
                    }
                }
            }
            if LocationAccess.alertsNeedPrecise(LocationService.shared.status, precise: LocationService.shared.precise, alertsOn: alertsOn) {
                note("Arrival alerts need Precise Location, which is off for Card Picker.",
                     button: "Open Settings", id: "alertsPreciseFix") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            if let notifications, let fix = LocationAccess.notificationsFix(notifications, alertsOn: alertsOn) {
                note("Notifications are off for Card Picker, so arrival alerts can't show.",
                     button: fix == .ask ? "Allow notifications" : "Notification Settings", id: "alertsNotificationsFix") {
                    apply(fix, settings: UIApplication.openNotificationSettingsURLString) { await requestNotifications() }
                }
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { notifications = await Notifications.authorizationStatus() }
        }
    }

    /// One thing that stops arrival alerts, and the button that fixes it.
    @ViewBuilder
    private func note(_ text: LocalizedStringKey, button: LocalizedStringKey, id: String, action: @escaping () -> Void) -> some View {
        Text(text).font(.footnote).foregroundStyle(Design.Palette.warning)
        Button(button, action: action)
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)   // only the button, not the whole row with the switch
            .accessibilityIdentifier(id)
    }

    /// Turning alerts on is when the app asks for "Always": arrival alerts are
    /// the one feature that needs location while the app is closed.
    private func set(_ on: Bool) async {
        if on {
            await requestNotifications()
            await LocationService.shared.requestAlways()
        }
        model.update { $0.savedPlaceAlerts = on }
    }

    /// iOS asks only the first time; either way, read the answer.
    private func requestNotifications() async {
        await Notifications.requestAuthorization()
        notifications = await Notifications.authorizationStatus()
    }

    private func apply(_ fix: LocationAccess.AlertsFix, settings: String, ask: @escaping @MainActor () async -> Void) {
        switch fix {
        case .ask:
            Task { await ask() }
        case .openSettings:
            if let url = URL(string: settings) { openURL(url) }
        case .restricted:
            break   // no button: nothing in the app's Settings page changes it
        }
    }
}

/// Save the spot you're standing in, with a name and category.
struct AddPlaceHere: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "us_supermarket"
    @State private var location: CLLocation?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Trader Joe's)", text: $name)
                    .accessibilityIdentifier("placeName")
                Picker("Category", selection: $category) {
                    // A brand found from the name (Marriott hotels) is hidden from
                    // pickers, so it is listed while selected.
                    let options = Categories.purchasable.contains(category) ? Categories.purchasable : [category] + Categories.purchasable
                    ForEach(options, id: \.self) { Text(Categories.label($0)).tag($0) }
                }
                Section {
                    if let location {
                        Text(String(format: "%.5f, %.5f", location.coordinate.latitude, location.coordinate.longitude))
                            .font(.footnote.monospaced())
                    } else if let error {
                        Text(error).foregroundStyle(Design.Palette.warning)
                    } else {
                        ProgressView("Getting your location…")
                    }
                }
            }
            .navigationTitle("Save this spot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let location else { return }
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        model.update { d in
                            guard d.savedPlaces.count < SavedPlace.maxCount else { return }
                            d.savedPlaces.append(SavedPlace(name: trimmed, latitude: location.coordinate.latitude,
                                                            longitude: location.coordinate.longitude, category: category, merchant: trimmed))
                        }
                        dismiss()
                    }
                    .disabled(location == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("savePlaceHere")
                }
            }
            .task {
                do { location = try await LocationService.shared.currentLocation() }
                catch { self.error = error.localizedDescription }
            }
            .onChange(of: name) { _, new in
                if let m = model.data.engine.merchant(for: new) { category = m.category }
            }
        }
    }
}
