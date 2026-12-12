import CoreLocation
import MapKit
import SwiftUI
import BestCardEngine
import CardPickerCore

/// The Map tab: Apple Maps around you with the paying places nearby as pins.
/// Tap the pin (or row) for the place you're at to get the card. Drag the map
/// and tap "Search this area" to pick a place somewhere else. Saved places
/// and their arrival alerts live at the bottom of the same list.
struct NearbyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var places: [NearbySearch.Place] = []
    @State private var status: String?
    @State private var loading = false
    @State private var asking: NearbySearch.Place?
    @State private var detail: NearbySearch.Place?
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var pinned: String?
    @State private var searchedCenter: CLLocationCoordinate2D?
    @State private var visibleCenter: CLLocationCoordinate2D?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.data.offlineMode {
                    Label("Offline mode is on, so the map and nearby lookups are off. Use the Pick tab or a saved place.", systemImage: "wifi.slash")
                        .font(.subheadline)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground))
                        .accessibilityIdentifier("offlineNotice")
                } else {
                    map.frame(height: 330)
                }
                List {
                    if !model.data.offlineMode {
                        if LocationAccess.mapNeedsSettings(LocationService.shared.status) {
                            Section { LocationOffBanner(restricted: LocationService.shared.status == .restricted) }
                        }
                        if let status {
                            Section { Text(status).foregroundStyle(.secondary) }
                        }
                        if !places.isEmpty {
                            Section {
                                ForEach(places) { place in row(place) }
                            } header: {
                                Text("Where are you?")
                            } footer: {
                                Text("Categories come from the store list or Apple Maps; the bank's merchant code can differ.")
                            }
                        }
                    }
                    SavedPlacesSection()
                }
            }
            .navigationTitle("Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(model.data.offlineMode || loading)
                        .accessibilityIdentifier("refreshNearby")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Label("Save this spot", systemImage: "plus") }
                        .disabled(model.data.savedPlaces.count >= SavedPlace.maxCount)
                        .accessibilityIdentifier("addPlaceHere")
                }
            }
            .task(id: [model.data.offlineMode, LocationAccess.mapNeedsSettings(LocationService.shared.status)]) {
                // The first lookup asks for "While Using" if it hasn't been
                // asked. It runs again when location is turned back on in Settings.
                await refresh()
            }
            .onChange(of: pinned) { _, key in
                if let key, let place = places.first(where: { $0.key == key }) { open(place) }
            }
            .sheet(item: $asking, onDismiss: { pinned = nil }) { place in
                CategoryPicker(title: "What kind of place is \(place.name)?") { category in
                    model.update { $0.placeCategories[place.key] = category }
                }
            }
            .sheet(item: $detail, onDismiss: { pinned = nil }) { place in
                NearbyDetail(place: place)
            }
            .sheet(isPresented: $adding) { AddPlaceHere() }
        }
    }

    private var map: some View {
        Map(position: $camera, selection: $pinned) {
            UserAnnotation()
            ForEach(places) { place in
                let category = model.data.resolve(place).category
                Marker(place.name, systemImage: Self.symbol(category),
                       coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
                    .tint(.blue)
                    .tag(place.key)
            }
            ForEach(model.data.savedPlaces) { saved in
                Annotation(saved.name, coordinate: CLLocationCoordinate2D(latitude: saved.latitude, longitude: saved.longitude)) {
                    Image(systemName: "star.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white, .orange)
                }
            }
        }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
        .onMapCameraChange(frequency: .onEnd) { visibleCenter = $0.region.center }
        .overlay(alignment: .top) {
            if movedAway {
                Button {
                    guard let c = visibleCenter else { return }
                    Task { await refresh(at: CLLocation(latitude: c.latitude, longitude: c.longitude)) }
                } label: {
                    Label("Search this area", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 10)
                .accessibilityIdentifier("searchThisArea")
            }
        }
        .overlay { if loading && places.isEmpty { ProgressView() } }
        .accessibilityIdentifier("nearbyMap")
    }

    /// The map was dragged far enough from the last search to offer a new one.
    private var movedAway: Bool {
        guard let v = visibleCenter, !loading else { return false }
        guard let s = searchedCenter else { return true }
        return Geo.distance(v.latitude, v.longitude, s.latitude, s.longitude) > 120
    }

    @ViewBuilder
    private func row(_ place: NearbySearch.Place) -> some View {
        let (answer, resolution) = model.data.answer(for: place)
        Button { open(place) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(place.name).font(.headline)
                    Spacer()
                    Text("\(Int(place.distance)) m").font(.caption).foregroundStyle(.secondary)
                }
                if let answer {
                    typeSize.badgeLayout {
                        CardBadge(card: answer.card)
                        Text("\(answer.card.name) · \(answer.rateText)").font(.subheadline)
                    }
                } else {
                    Text(model.data.noAnswerText()).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(resolution.source == .unknown ? "Category unknown: tap to set it" : "Likely \(Categories.inSentence(resolution.category))")
                    .font(.caption).foregroundStyle(resolution.source == .unknown ? .orange : .secondary)
            }
            // At the accessibility text sizes the list can size a row too short,
            // cutting a line to "Chase Sapphire…"; this keeps every line whole.
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nearby-\(place.name)")
    }

    private func open(_ place: NearbySearch.Place) {
        if model.data.resolve(place).source == .unknown { asking = place } else { detail = place }
    }

    /// Around you (nil), or around a spot you dragged the map to.
    private func refresh(at center: CLLocation? = nil) async {
        guard !model.data.offlineMode else { places = []; return }
        loading = true
        defer { loading = false }
        do {
            let loc: CLLocation
            if let center {
                loc = center
            } else {
                loc = try await LocationService.shared.currentLocation()
                camera = .region(MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 450, longitudinalMeters: 450))
            }
            let radius = center == nil ? NearbySearch.listRadius : NearbySearch.areaRadius
            places = try await NearbySearch.search(around: loc, radius: radius, limit: NearbySearch.mapLimit, offline: model.data.offlineMode)
            searchedCenter = loc.coordinate
            visibleCenter = loc.coordinate
            status = places.isEmpty ? "No stores found here. Drag the map and tap Search this area." : nil
        } catch LocationService.LocationError.notAuthorized {
            status = nil   // LocationOffBanner says so
        } catch {
            status = error.localizedDescription
        }
    }

    static func symbol(_ category: String) -> String {
        GridTile.all.first { $0.category == category }?.symbol ?? "mappin"
    }
}

/// Shown only when location is off for the app: iOS asks once, so after a
/// "Don't Allow" only the Settings app can turn it back on.
struct LocationOffBanner: View {
    @Environment(\.openURL) private var openURL
    /// Screen Time or device management limits location, which the app's page
    /// in the Settings app can't change, so there is no button.
    var restricted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(restricted ? "Location is restricted on this iPhone." : "Location is off for Card Picker.")
                .font(.subheadline.weight(.semibold))
            if restricted {
                Text("Screen Time or device management limits it. Drag the map and tap Search this area to see stores.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Turn it on in Settings to see the stores around you, or drag the map and tap Search this area.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("openLocationSettings")
            }
        }
    }
}

struct NearbyDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let place: NearbySearch.Place
    @State private var changing = false

    var body: some View {
        let (answer, resolution) = model.data.answer(for: place)
        let saved = model.data.savedPlaces.contains { PlaceKey.make(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) == place.key }
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let answer {
                        AnswerView(answer: answer, placeName: place.name)
                    } else {
                        Text(model.data.noAnswerText(at: place.name)).font(.callout).foregroundStyle(.secondary)
                    }
                    Button(saved ? "Saved" : "Save this place for arrival alerts") {
                        model.update { d in
                            guard d.savedPlaces.count < SavedPlace.maxCount else { return }
                            d.savedPlaces.append(SavedPlace(name: place.name, latitude: place.latitude, longitude: place.longitude,
                                                            category: resolution.category, merchant: place.name))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(saved || model.data.savedPlaces.count >= SavedPlace.maxCount)
                    .accessibilityIdentifier("savePlace")
                    if model.data.savedPlaces.count >= SavedPlace.maxCount && !saved {
                        Text("iOS allows 20 monitored places. Remove one from Saved places first.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Wrong category? Change it") { changing = true }
                }
                .padding()
            }
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $changing) {
                CategoryPicker(title: "What kind of place is \(place.name)?") { category in
                    model.update { $0.placeCategories[place.key] = category }
                }
            }
        }
        .onAppear { if let answer { model.record(answer, placeName: place.name) } }
    }
}

struct CategoryPicker: View {
    let title: String
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Categories.purchasable, id: \.self) { c in
                Button(Categories.label(c)) { onPick(c); dismiss() }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

