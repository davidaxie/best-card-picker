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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var places: [NearbySearch.Place] = []
    @State private var status: String?
    @State private var loading = false
    @State private var asking: NearbySearch.Place?
    @State private var detail: NearbySearch.Place?
    /// A place whose category was just picked: its card opens once the picker closes.
    @State private var categorized: NearbySearch.Place?
    /// On you only when location is allowed: following you without it, MapKit
    /// checks location services on the main thread (a runtime warning). Once
    /// allowed, the first lookup moves the map to you.
    @State private var camera: MapCameraPosition = LocationService.shared.canLocate ? .userLocation(fallback: .automatic) : .automatic
    @State private var pinned: String?
    @State private var searchedCenter: CLLocationCoordinate2D?
    @State private var visibleCenter: CLLocationCoordinate2D?
    /// The map's height in degrees; zoomed out to a state or the whole country,
    /// "this area" is too big to search.
    @State private var visibleSpan: CLLocationDegrees = 0
    @State private var adding = false

    /// The map's height: 330 points, less on short screens so the list keeps
    /// room for a few rows (on an iPhone SE, a 330 point map left one).
    static func mapHeight(in height: CGFloat) -> CGFloat {
        min(330, max(200, height - 300))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    if !model.data.offlineMode {
                        map.frame(height: Self.mapHeight(in: proxy.size.height))
                    }
                    List {
                        if model.data.offlineMode {
                            // In the list, so at large text sizes it scrolls instead of being cut short.
                            Section {
                                Label("Offline mode is on, so the map and nearby lookups are off. Use the Pick tab or a saved place.", systemImage: "wifi.slash")
                                    .accessibilityIdentifier("offlineNotice")
                            }
                        } else {
                            if let note = LocationService.shared.note {
                                Section { LocationOffBanner(note: note) }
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
                    // Pull down to look again, as in any iOS list (the toolbar button stays).
                    .refreshable { if !model.data.offlineMode { await refresh() } }
                    // A new list when the text size changes: the old one kept its
                    // scroll offset and row heights and showed nothing until relaunch.
                    .id(typeSize)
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
            .task(id: LookupTrigger(offline: model.data.offlineMode, note: LocationService.shared.note)) {
                // The first lookup asks for "While Using" if it hasn't been asked.
                // It runs again when location or Precise Location is turned back on in Settings.
                await refresh()
            }
            .onChange(of: pinned) { _, key in
                if let key, let place = places.first(where: { $0.key == key }) { open(place) }
            }
            .sheet(item: $asking, onDismiss: {
                pinned = nil
                detail = categorized
                categorized = nil
            }) { place in
                CategoryPicker(title: "What kind of place is \(place.name)?") { category in
                    model.update { $0.placeCategories[place.key] = category }
                    categorized = place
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
            // Only when allowed, for the same reason as the camera.
            if LocationService.shared.canLocate {
                UserAnnotation()
            }
            ForEach(places) { place in
                let category = model.data.resolve(place).category
                Marker(place.name, systemImage: Self.symbol(category),
                       coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
                    .tint(Color.accentColor)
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
            if LocationService.shared.canLocate {
                MapUserLocationButton()
            }
            MapCompass()
        }
        .onMapCameraChange(frequency: .onEnd) {
            visibleCenter = $0.region.center
            visibleSpan = $0.region.span.latitudeDelta
        }
        // On the map alone: on the whole view it would replace the overlays' own identifiers.
        .accessibilityIdentifier("nearbyMap")
        .overlay(alignment: .top) {
            if movedAway && visibleSpan > Self.searchableSpan {
                Label("Zoom in to search this area", systemImage: "plus.magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, Design.Space.l).padding(.vertical, Design.Space.s)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, Design.Space.m)
                    .transition(.arrive(reduceMotion: reduceMotion))
                    .accessibilityElement(children: .combine)   // read once, not label then icon
                    .accessibilityIdentifier("zoomInToSearch")
            } else if movedAway {
                Button {
                    guard let c = visibleCenter else { return }
                    Task { await refresh(at: CLLocation(latitude: c.latitude, longitude: c.longitude)) }
                } label: {
                    Label("Search this area", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, Design.Space.m)
                .transition(.arrive(reduceMotion: reduceMotion))
                .accessibilityIdentifier("searchThisArea")
            }
        }
        .animation(Design.Motion.content, value: movedAway)
        .animation(Design.Motion.content, value: visibleSpan > Self.searchableSpan)
        .overlay { if loading && places.isEmpty { ProgressView() } }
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
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(place.name).font(.headline)
                    Spacer()
                    Text(Self.distance(place.distance)).font(.caption).foregroundStyle(.secondary)
                }
                if let answer {
                    typeSize.badgeLayout {
                        CardBadge(card: answer.card)
                            .accessibilityHidden(true)   // the name follows
                        Text("\(answer.card.name) · \(answer.rateText)").font(.subheadline)
                    }
                } else {
                    Text(model.data.noAnswerText()).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(resolution.source == .unknown ? "Category unknown: tap to set it" : "Likely \(Categories.inSentence(resolution.category))")
                    .font(.caption).foregroundStyle(resolution.source == .unknown ? Design.Palette.warning : .secondary)
            }
            // At the accessibility text sizes the list can size a row too short,
            // cutting a line to "Chase Sapphire…"; this keeps every line whole.
            .fixedSize(horizontal: false, vertical: true)
            // The default List button style highlights the row when tapped; it
            // would also tint every line, so the text keeps its own colours.
            .foregroundStyle(Color.primary)
        }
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
            let found = try await NearbySearch.search(around: loc, radius: radius, limit: NearbySearch.mapLimit, offline: model.data.offlineMode)
            withAnimation(Design.Motion.content) { places = found }
            searchedCenter = loc.coordinate
            visibleCenter = loc.coordinate
            status = places.isEmpty ? "No stores found here. Drag the map and tap Search this area." : nil
        } catch LocationService.LocationError.notAuthorized, LocationService.LocationError.approximate {
            status = nil   // LocationOffBanner says so
        } catch {
            status = error.localizedDescription
        }
    }

    /// About 30 miles of map, top to bottom: a city, not a state.
    static let searchableSpan: CLLocationDegrees = 0.5

    /// "150 ft" or "0.2 mi" in the US, "50 m" where people use metres.
    static func distance(_ meters: Double, locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
    }

    static func symbol(_ category: String) -> String {
        GridTile.all.first { $0.category == category }?.symbol ?? "mappin"
    }
}

/// What re-runs the nearby lookup.
private struct LookupTrigger: Equatable {
    var offline: Bool
    var note: LocationAccess.Note?
}

/// Shown when the app can't find you well enough: iOS asks once, so after a
/// "Don't Allow" only the Settings app can turn location (or Precise
/// Location) back on.
struct LocationOffBanner: View {
    @Environment(\.openURL) private var openURL
    /// For `.restricted`, Screen Time or device management limits location,
    /// which the app's page in the Settings app can't change: no button.
    var note: LocationAccess.Note

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch note {
            case .off: Text("Location is off for Card Picker.").font(.subheadline.weight(.semibold))
            case .restricted: Text("Location is restricted on this iPhone.").font(.subheadline.weight(.semibold))
            case .approximate: Text("Precise Location is off for Card Picker.").font(.subheadline.weight(.semibold))
            }
            if note == .restricted {
                Text("Screen Time or device management limits it. Drag the map and tap Search this area to see stores.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Turn it on in Settings to see the stores around you, or drag the map and tap Search this area.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let (answer, resolution) = model.data.answer(for: place)
        let saved = model.data.savedPlaces.contains { PlaceKey.make(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) == place.key }
        NavigationStack {
            ScrollView {
                VStack(spacing: Design.Space.l) {
                    if let answer {
                        AnswerView(answer: answer, placeName: place.name)
                    } else {
                        Text(model.data.noAnswerText(at: place.name)).font(.callout).foregroundStyle(.secondary)
                    }
                    if saved {
                        // A confirmation, not a greyed-out button that looks broken.
                        Label("Saved for arrival alerts", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(Design.Palette.positive)
                            .frame(minHeight: 50)
                            .transition(.opacity)
                            .accessibilityIdentifier("placeSaved")
                    } else {
                        Button("Save this place for arrival alerts") {
                            withAnimation(Design.Motion.content) {
                                model.update { d in
                                    guard d.savedPlaces.count < SavedPlace.maxCount else { return }
                                    d.savedPlaces.append(SavedPlace(name: place.name, latitude: place.latitude, longitude: place.longitude,
                                                                    category: resolution.category, merchant: place.name))
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.data.savedPlaces.count >= SavedPlace.maxCount)
                        .accessibilityIdentifier("savePlace")
                    }
                    if model.data.savedPlaces.count >= SavedPlace.maxCount && !saved {
                        Text("iOS allows 20 monitored places. Remove one from Saved places first.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Wrong category? Change it") { changing = true }
                }
                .padding()
                .sensoryFeedback(.success, trigger: saved) { _, now in now }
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
        // Half height fits the answer and its buttons; the accessibility text
        // sizes need the whole screen.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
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

