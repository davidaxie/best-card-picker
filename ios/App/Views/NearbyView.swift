import CoreLocation
import MapKit
import SwiftUI
import BestCardEngine
import CardPickerCore

/// The Map tab: Apple Maps around you, full screen, under a card you drag
/// between three heights, as in Apple Maps. The card holds a search field,
/// the paying places nearby (also pins on the map) and your saved places.
/// Tap a pin or row for the place you're at to get the card. Drag the map
/// and tap "Search this area" to pick a place somewhere else.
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
    /// A region set from code, until the map has moved there.
    @State private var framing: MKCoordinateRegion?
    /// The map's bottom inset: the card's top, once it comes to rest
    /// (keepMapStill). Changed at every step of a drag it makes the map jump.
    @State private var mapInset: CGFloat = 0
    /// Where the map is as it moves, for keepMapStill. Not observed: it changes
    /// at every frame of a pan.
    @State private var mapCamera = MapCameraBox()
    @State private var pinned: String?
    /// Where the map was centred when its nearby places were looked up (or
    /// would be now, for the same view: keepMapStill).
    @State private var placesCenter: CLLocationCoordinate2D?
    /// Where the map was centred on a search's results (the same way).
    @State private var resultsCenter: CLLocationCoordinate2D?
    @State private var visibleRegion: MKCoordinateRegion?
    /// Where you were at the last lookup around you; search results measure from here.
    @State private var userLocation: CLLocation?
    @State private var adding = false
    @State private var card = MapCardModel()
    @Namespace private var mapScope

    // The search field at the top of the card.
    @State private var query = ""
    /// The search is open: the field has had focus and Cancel hasn't been tapped.
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @State private var detentBeforeSearch: CardDetent?
    /// Places from Apple Maps matching the search, also the map's pins.
    @State private var results: [NearbySearch.Place] = []
    @State private var resultsStatus: String?
    @State private var resultsLoading = false
    /// Bumped by "Search this area" during a search, to look again there.
    @State private var searchRound = 0
    @State private var storeAnswer: BrandIndex.Hit?

    private var offline: Bool { model.data.offlineMode }
    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Typed enough to search: the store list needs two letters.
    private var showsResults: Bool { searching && searchText.count >= 2 }
    /// The pins: search results during a search, the places around you otherwise.
    private var shownPlaces: [NearbySearch.Place] { showsResults ? results : places }

    var body: some View {
        // Inside the safe area, to read it (without the keyboard's, so the card
        // stays put while typing); the map and the card then use the whole screen.
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let layout = CardLayout(height: proxy.size.height + insets.top + insets.bottom,
                                    safeTop: insets.top, safeBottom: insets.bottom, header: card.headerHeight)
            ZStack(alignment: .top) {
                if offline {
                    Color(.systemGroupedBackground)
                } else {
                    map
                    areaSearch
                        .padding(.top, layout.safeTop + Design.Space.s)
                        .padding(.horizontal, Design.Space.l)
                    MapCompass(scope: mapScope)
                        .padding(.top, layout.safeTop + Design.Space.s)
                        .padding(.trailing, Design.Space.m)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    FloatingMapControls(card: card, canLocate: LocationService.shared.canLocate,
                                        following: camera.followsUserLocation, refreshDisabled: loading,
                                        refresh: { Task { await refresh() } }, locate: locate)
                }
                MapCard(card: card) {
                    header
                } content: {
                    list
                }
            }
            .mapScope(mapScope)
            .ignoresSafeArea(.container)
            .onChange(of: layout, initial: true) { _, layout in card.layout = layout }
        }
        .ignoresSafeArea(.keyboard)
        .onChange(of: offline, initial: true) { _, offline in
            card.draggable = !offline
            if offline { results = [] }
        }
        .onChange(of: reduceMotion, initial: true) { _, reduce in card.reduceMotion = reduce }
        .onAppear { card.onDragStart = { searchFocused = false } }
        .onChange(of: searchFocused) { _, focused in
            // Focus from anywhere, VoiceOver's double-tap included, opens the
            // search, and the card rises over the keyboard.
            guard focused else { return }
            if !searching {
                beginSearch()
            } else if card.draggable && card.detent != .expanded {
                card.move(to: .expanded)
            }
        }
        .onChange(of: searchText) {
            // Another search: the last one's places and pins go until its own arrive.
            results = []
            resultsStatus = nil
        }
        .task(id: LookupTrigger(offline: offline, note: LocationService.shared.note)) {
            // The first lookup asks for "While Using" if it hasn't been asked.
            // It runs again when location or Precise Location is turned back on in Settings.
            await refresh()
        }
        .task(id: SearchTrigger(text: showsResults && !offline ? searchText : "", round: searchRound)) {
            await search()
        }
        .onChange(of: pinned) { _, key in
            if let key, let place = shownPlaces.first(where: { $0.key == key }) { open(place) }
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
        .sheet(item: $storeAnswer) { StoreAnswerSheet(hit: $0) }
        .sheet(isPresented: $adding) { AddPlaceHere() }
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, selection: $pinned, scope: mapScope) {
                // Only when allowed, for the same reason as the camera.
                if LocationService.shared.canLocate {
                    UserAnnotation()
                }
                ForEach(shownPlaces) { place in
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
            // The compass sits under the status bar, and the locate button above
            // the card with Refresh (FloatingMapControls).
            .mapControls {}
            .onMapCameraChange(frequency: .continuous) { mapCamera.camera = $0.camera }
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleRegion = context.region
                if let framing, Self.isShowing(context.region, framing) { self.framing = nil }
            }
            // On the map alone: on the whole view it would replace the overlays' own identifiers.
            .accessibilityIdentifier("nearbyMap")
            .safeAreaPadding(.top, card.layout.safeTop)
            .safeAreaPadding(.bottom, mapInset)
            .ignoresSafeArea()
            // Under a full-height card the map can't be seen or touched.
            .accessibilityHidden(card.restingDetent == .expanded)
            .onChange(of: card.layout.mapInset(restingAt: card.restingDetent), initial: true) { old, new in
                keepMapStill(insetFrom: old, to: new, proxy: proxy)
            }
        }
    }

    /// The card came to rest somewhere new, and the map's bottom inset follows
    /// it, so Apple Maps' logo and Legal link sit just above the card. MapKit
    /// keeps the map's middle in the middle of what's uncovered, so on its own
    /// the map would jump by half the change, and a region it's still moving to
    /// would be fitted again (zoomed) to the new space. In the same moment as
    /// the inset: a camera that keeps what's on screen where it is, or that
    /// region resized to keep its zoom. Following you, the map keeps you in the
    /// middle, as in Maps.
    private func keepMapStill(insetFrom old: CGFloat, to new: CGFloat, proxy: MapProxy) {
        defer { mapInset = new }
        guard old != new, !camera.followsUserLocation else { return }
        if let framing, camera.region != nil {
            let uncovered = { (inset: CGFloat) in max(1, card.layout.height - card.layout.safeTop - inset) }
            let resized = MKCoordinateRegion(center: framing.center, span: MKCoordinateSpan(
                latitudeDelta: min(framing.span.latitudeDelta * uncovered(new) / uncovered(old), 170),
                longitudeDelta: framing.span.longitudeDelta))
            self.framing = resized
            camera = .region(resized)
        } else if let now = mapCamera.camera,
                  let middle = proxy.convert(now.centerCoordinate, to: .local),
                  let center = proxy.convert(CGPoint(x: middle.x, y: middle.y + (old - new) / 2), from: .local) {
            camera = .camera(MapCamera(centerCoordinate: center, distance: now.distance, heading: now.heading, pitch: now.pitch))
            // The middle moved over a map that didn't: so do the places' and
            // results' middles, or Search this area would offer itself.
            let move = { (c: CLLocationCoordinate2D) in
                CLLocationCoordinate2D(latitude: c.latitude + center.latitude - now.centerCoordinate.latitude,
                                       longitude: c.longitude + center.longitude - now.centerCoordinate.longitude)
            }
            placesCenter = placesCenter.map(move)
            resultsCenter = resultsCenter.map(move)
        }
    }

    /// "Search this area" after the map was dragged away from its pins, or
    /// "Zoom in" when the map shows too much to search.
    @ViewBuilder
    private var areaSearch: some View {
        Group {
            if movedAway && (visibleRegion?.span.latitudeDelta ?? 0) > Self.searchableSpan {
                Label("Zoom in to search this area", systemImage: "plus.magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, Design.Space.l).padding(.vertical, Design.Space.s)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.arrive(reduceMotion: reduceMotion))
                    .accessibilityElement(children: .combine)   // read once, not label then icon
                    .accessibilityIdentifier("zoomInToSearch")
            } else if movedAway {
                Button {
                    guard let center = visibleRegion?.center else { return }
                    if showsResults {
                        searchRound += 1
                    } else {
                        Task { await refresh(at: CLLocation(latitude: center.latitude, longitude: center.longitude)) }
                    }
                } label: {
                    Label("Search this area", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .transition(.arrive(reduceMotion: reduceMotion))
                .accessibilityIdentifier("searchThisArea")
            }
        }
        .animation(Design.Motion.content, value: movedAway)
        .animation(Design.Motion.content, value: (visibleRegion?.span.latitudeDelta ?? 0) > Self.searchableSpan)
    }

    /// The map was dragged far enough from the last lookup to offer a new one.
    private var movedAway: Bool {
        guard let visible = visibleRegion?.center, !loading, !resultsLoading else { return false }
        guard let searched = showsResults ? resultsCenter : placesCenter else { return true }
        return Geo.distance(visible.latitude, visible.longitude, searched.latitude, searched.longitude) > 120
    }

    /// Back to where you are now (not where you were at the last lookup).
    private func locate() {
        Task {
            guard let location = try? await LocationService.shared.currentLocation() else {
                await refresh()   // says why, in the list
                return
            }
            userLocation = location
            show(MKCoordinateRegion(center: location.coordinate, latitudinalMeters: Self.aroundYou, longitudinalMeters: Self.aroundYou))
        }
    }

    // MARK: Card

    /// The search field, always showing, with Save this spot beside it, or
    /// Cancel during a search.
    private var header: some View {
        HStack(spacing: Design.Space.s) {
            searchField
            if searching {
                Button("Cancel", action: endSearch)
                    .fixedSize()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("cancelSearch")
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                Button { adding = true } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.data.savedPlaces.count >= SavedPlace.maxCount)
                .accessibilityLabel("Save this spot")
                .accessibilityIdentifier("addPlaceHere")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Design.Space.l)
        .padding(.top, card.draggable ? 0 : Design.Space.s)
        .padding(.bottom, Design.Space.m)
        .animation(Design.Motion.select, value: searching)
    }

    private var searchField: some View {
        HStack(spacing: Design.Space.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(offline ? "Search the store list" : "Search stores and places", text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(submitSearch)
                // Closed, a tap or drag anywhere on the field goes to the card.
                .allowsHitTesting(searching)
                .accessibilityIdentifier("mapSearchField")
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear text")
                .accessibilityIdentifier("clearSearch")
            }
        }
        .padding(.horizontal, Design.Space.m)
        .frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { if !searching { beginSearch() } }
        .accessibilityAction(.escape) { if searching { endSearch() } }
    }

    private var list: some View {
        List {
            if showsResults {
                searchResults
            } else if offline {
                // In the list, so at large text sizes it scrolls instead of being cut short.
                Section {
                    Label("Offline mode is on, so the map and nearby lookups are off. Search the store list above, or use the Pick tab or a saved place.", systemImage: "wifi.slash")
                        .accessibilityIdentifier("offlineNotice")
                }
                SavedPlacesSection()
            } else {
                nearby
                SavedPlacesSection()
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.top, Design.Space.xs, for: .scrollContent)
        // The card's drag takes over the list's at its top (CardScrollHandoff).
        .background(ScrollViewFinder { [card] in card.handoff.attach(to: $0) })
        // A new list when the text size changes: the old one kept its
        // scroll offset and row heights and showed nothing until relaunch.
        .id(typeSize)
    }

    @ViewBuilder
    private var nearby: some View {
        if let note = LocationService.shared.note {
            Section { LocationOffBanner(note: note) }
        }
        if loading && places.isEmpty {
            Section { ProgressRow(text: "Looking for stores around you…") }
        } else if let status {
            Section { Text(status).foregroundStyle(.secondary) }
        }
        if !places.isEmpty {
            Section {
                ForEach(places) { place in row(place, showsDistance: true) }
            } header: {
                Text("Where are you?")
            } footer: {
                Text("Categories come from the store list or Apple Maps; the bank's merchant code can differ.")
            }
        }
    }

    /// Apple Maps' places matching the search (also pins on the map), then
    /// the store list, which needs no connection and no location.
    @ViewBuilder
    private var searchResults: some View {
        if !offline {
            Section {
                if results.isEmpty {
                    if resultsLoading {
                        ProgressRow(text: "Searching Apple Maps…")
                    } else if let resultsStatus {
                        Text(resultsStatus).foregroundStyle(.secondary)
                            .accessibilityIdentifier("searchStatus")
                    }
                } else {
                    ForEach(results) { place in row(place, showsDistance: userLocation != nil) }
                }
            } header: {
                Text("Places nearby")
            }
        }
        let hits = BrandIndex.shared.search(searchText, limit: 8)
        Section {
            if hits.isEmpty {
                Text("\(searchText) isn't in the store list.").foregroundStyle(.secondary)
                    .accessibilityIdentifier("storeNoMatch")
            } else {
                ForEach(hits) { hit in storeRow(hit) }
            }
        } header: {
            Text("Store list")
        } footer: {
            Text("Store list from the name-suggestion-index (OpenStreetMap contributors). The bank's merchant code can differ.")
        }
    }

    @ViewBuilder
    private func row(_ place: NearbySearch.Place, showsDistance: Bool) -> some View {
        let (answer, resolution) = model.data.answer(for: place)
        Button { open(place) } label: {
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(place.name).font(.headline)
                    Spacer()
                    if showsDistance {
                        Text(Self.distance(place.distance)).font(.caption).foregroundStyle(.secondary)
                    }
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

    /// A chain from the store list, with its card, like a nearby row.
    private func storeRow(_ hit: BrandIndex.Hit) -> some View {
        let answer = model.answer(for: Self.context(hit))
        return Button {
            searchFocused = false
            storeAnswer = hit
        } label: {
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                Text(hit.name).font(.headline)
                if let answer {
                    typeSize.badgeLayout {
                        CardBadge(card: answer.card)
                            .accessibilityHidden(true)   // the name follows
                        Text("\(answer.card.name) · \(answer.rateText)").font(.subheadline)
                    }
                } else {
                    Text(model.data.noAnswerText()).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(Categories.label(hit.category)).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Color.primary)
        }
        .accessibilityIdentifier("store-\(hit.name)")
    }

    // MARK: Search

    private func beginSearch() {
        guard !searching else { return }
        detentBeforeSearch = card.detent
        searching = true
        if card.draggable { card.move(to: .expanded) }
        searchFocused = true
    }

    /// Cancel: the field empties and the card goes back to where it was.
    private func endSearch() {
        searchFocused = false
        searching = false
        query = ""
        results = []
        resultsStatus = nil
        if card.draggable, let before = detentBeforeSearch { card.move(to: before) }
        detentBeforeSearch = nil
    }

    /// Return puts the keyboard away; at half height both the results and
    /// their pins show.
    private func submitSearch() {
        searchFocused = false
        if card.draggable && showsResults && card.detent == .expanded { card.move(to: .medium) }
    }

    /// Apple Maps' places for the search, around the part of the map in view.
    private func search() async {
        let text = showsResults && !offline ? searchText : ""
        guard !text.isEmpty else {
            results = []
            resultsStatus = nil
            resultsLoading = false
            return
        }
        resultsLoading = true
        // Typing: wait for a pause, so each letter isn't a lookup (Apple Maps limits them).
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        // Before the map first settles it has no region yet: search around you.
        let region = visibleRegion ?? userLocation.map {
            MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: Self.aroundYou, longitudinalMeters: Self.aroundYou)
        }
        do {
            let found = try await NearbySearch.search(text, in: region, from: userLocation, offline: offline)
            guard !Task.isCancelled else { return }
            withAnimation(Design.Motion.content) { results = found }
            if found.isEmpty {
                resultsStatus = "No places matching \(text) here. Drag the map and tap Search this area."
                resultsCenter = region?.center
            } else {
                resultsStatus = nil
                let fitted = MKCoordinateRegion(fitting: found.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                resultsCenter = fitted.center
                show(fitted)
            }
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            resultsStatus = error.localizedDescription
        }
        resultsLoading = false
    }

    private func show(_ region: MKCoordinateRegion, animated: Bool = true) {
        framing = region
        if animated {
            withAnimation(Design.Motion.content) { camera = .region(region) }
        } else {
            camera = .region(region)
        }
    }

    /// The map shows about `region`: near its centre, fitted to it one way
    /// or the other. (Not the map's first move to you, which ends at about the
    /// same centre, zoomed out.)
    static func isShowing(_ visible: MKCoordinateRegion, _ region: MKCoordinateRegion) -> Bool {
        let metersPerDegree = 111_000.0
        let off = CLLocation(latitude: visible.center.latitude, longitude: visible.center.longitude)
            .distance(from: CLLocation(latitude: region.center.latitude, longitude: region.center.longitude))
        let fit = min(visible.span.latitudeDelta / region.span.latitudeDelta, visible.span.longitudeDelta / region.span.longitudeDelta)
        return off <= region.span.latitudeDelta * metersPerDegree / 10 && (0.8...1.25).contains(fit)
    }

    // MARK: Nearby

    private func open(_ place: NearbySearch.Place) {
        searchFocused = false
        if model.data.resolve(place).source == .unknown { asking = place } else { detail = place }
    }

    /// Around you (nil), or around a spot you dragged the map to.
    private func refresh(at center: CLLocation? = nil) async {
        guard !offline else { places = []; return }
        loading = true
        defer { loading = false }
        do {
            let loc: CLLocation
            let mapCenter: CLLocationCoordinate2D
            if let center {
                loc = center
                mapCenter = center.coordinate
            } else {
                loc = try await LocationService.shared.currentLocation()
                userLocation = loc
                let region = MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: Self.aroundYou, longitudinalMeters: Self.aroundYou)
                show(region, animated: false)
                mapCenter = region.center
            }
            let radius = center == nil ? NearbySearch.listRadius : NearbySearch.areaRadius
            let found = try await NearbySearch.search(around: loc, radius: radius, limit: NearbySearch.mapLimit, offline: offline)
            withAnimation(Design.Motion.content) { places = found }
            placesCenter = mapCenter
            status = places.isEmpty ? "No stores found here. Drag the map and tap Search this area." : nil
        } catch LocationService.LocationError.notAuthorized, LocationService.LocationError.approximate {
            status = nil   // LocationOffBanner says so
        } catch {
            status = error.localizedDescription
        }
    }

    /// The map around you: the 200 m list radius each way, and some room.
    static let aroundYou: CLLocationDistance = 600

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

    static func context(_ hit: BrandIndex.Hit) -> PurchaseContext {
        PurchaseContext(category: hit.category, merchant: hit.name, channel: .inStore)
    }
}

/// What re-runs the search: the text, or "Search this area".
private struct SearchTrigger: Equatable {
    var text: String
    var round: Int
}

/// Where the map is as it moves. A class, so writing it doesn't redraw the view.
private final class MapCameraBox {
    var camera: MapCamera?
}

/// Refresh and Show my location, stacked like Apple Maps' controls, just
/// above the card's top edge. They fade out as the card rises past half height.
private struct FloatingMapControls: View {
    let card: MapCardModel
    let canLocate: Bool
    let following: Bool
    let refreshDisabled: Bool
    let refresh: () -> Void
    let locate: () -> Void

    /// The glyphs fill fixed 44-point buttons, as Apple Maps' controls do: past
    /// this size they'd overflow, so at the accessibility sizes a long press
    /// shows them large instead (the buttons still see the full text size).
    private static let largestGlyph = DynamicTypeSize.xxxLarge

    var body: some View {
        let layout = card.layout
        let visibility = min(max((card.top - (layout.medium - 60)) / 60, 0), 1)
        VStack(spacing: 0) {
            Button(action: refresh) {
                Image(systemName: "arrow.clockwise")
                    .dynamicTypeSize(...Self.largestGlyph)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(refreshDisabled)
            .accessibilityLabel("Refresh")
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("refreshNearby")
            if canLocate {
                Divider().frame(width: 28)
                Button(action: locate) {
                    Image(systemName: following ? "location.fill" : "location")
                        .dynamicTypeSize(...Self.largestGlyph)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Show my location")
                .accessibilityShowsLargeContentViewer()
                .accessibilityIdentifier("locateMe")
            }
        }
        .font(.body.weight(.medium))
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .floatingControlBackground(cornerRadius: 12)
        .padding(.trailing, Design.Space.m)
        .padding(.bottom, Design.Space.s)
        .frame(maxWidth: .infinity, maxHeight: max(0, card.top), alignment: .bottomTrailing)
        .opacity(visibility)
        .allowsHitTesting(visibility > 0.5)
        .accessibilityHidden(visibility < 0.5)
    }
}

/// A row that says something is loading.
private struct ProgressRow: View {
    let text: String

    var body: some View {
        HStack(spacing: Design.Space.m) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A store from the store list: its card, as the Pick tab shows it.
struct StoreAnswerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let hit: BrandIndex.Hit

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.l) {
                    if let answer = model.answer(for: NearbyView.context(hit)) {
                        AnswerView(answer: answer, placeName: hit.name)
                    } else {
                        Text(model.data.noAnswerText(at: hit.name)).font(.callout).foregroundStyle(.secondary)
                    }
                    if hit.verify {
                        Text("\(hit.name) runs several kinds of store; this assumes \(Categories.inSentence(hit.category)).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle(hit.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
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

extension MKCoordinateRegion {
    /// Every coordinate in view, with room around them for the pins' heads
    /// and Search this area, and at least about 400 m, so one place isn't
    /// shown at street level.
    init(fitting coordinates: [CLLocationCoordinate2D]) {
        guard let first = coordinates.first else { self.init(); return }
        var south = first.latitude, north = first.latitude, west = first.longitude, east = first.longitude
        for c in coordinates {
            south = min(south, c.latitude); north = max(north, c.latitude)
            west = min(west, c.longitude); east = max(east, c.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2)
        let minimum = MKCoordinateRegion(center: center, latitudinalMeters: 400, longitudinalMeters: 400).span
        self.init(center: center, span: MKCoordinateSpan(
            latitudeDelta: min(max((north - south) * 1.6, minimum.latitudeDelta), 170),
            longitudeDelta: min(max((east - west) * 1.3, minimum.longitudeDelta), 360)))
    }
}
