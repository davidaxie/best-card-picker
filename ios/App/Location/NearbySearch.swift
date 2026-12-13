import CoreLocation
import Foundation
import MapKit
import BestCardEngine
import CardPickerCore

/// The app's only network use: an MKLocalPointsOfInterestRequest, which sends
/// the phone's location to Apple. Never called in Offline mode.
@MainActor
enum NearbySearch {
    struct Place: Identifiable, Equatable {
        var id: String { key }
        var name: String
        var latitude: Double
        var longitude: Double
        var distance: Double
        var poiCategory: MKPointOfInterestCategory?
        var key: String { PlaceKey.make(name: name, latitude: latitude, longitude: longitude) }
    }

    enum SearchError: LocalizedError, Equatable {
        case offline
        /// No internet connection, or Apple's servers can't be reached.
        case noConnection
        /// Apple Maps limits how often an app may look up places.
        case busy
        case failed

        var errorDescription: String? {
            switch self {
            case .offline: return "Offline mode is on, so nearby lookups are off. Use the category grid or a saved place."
            case .noConnection: return "Can't reach Apple Maps. Check your connection, or use the category grid or a saved place."
            case .busy: return "Apple Maps is busy. Try again in a minute, or use the category grid."
            case .failed: return "Apple Maps couldn't look up nearby places. Try again, or use the category grid."
            }
        }

        /// What a MapKit lookup error means for the person, or nil when it
        /// only means nothing was found there (MapKit's "placemark not found").
        init?(lookupError error: Error) {
            let ns = error as NSError
            // The network error can sit a few levels down, under MapKit's own.
            let chain = sequence(first: ns) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
            if chain.prefix(5).contains(where: { $0.domain == NSURLErrorDomain }) {
                self = .noConnection
            } else if ns.domain == MKError.errorDomain {
                switch UInt(exactly: ns.code).flatMap(MKError.Code.init(rawValue:)) {
                case .placemarkNotFound: return nil
                case .loadingThrottled: self = .busy
                default: self = .failed
                }
            } else {
                self = .failed
            }
        }
    }

    /// Places where you pay at a register. Offices, clinics, parks and
    /// uncategorized businesses would otherwise crowd stores out of the list.
    static let payingCategories: [MKPointOfInterestCategory] = [
        .restaurant, .cafe, .bakery, .brewery, .winery, .nightlife,
        .foodMarket, .store, .gasStation, .evCharger, .pharmacy,
        .hotel, .parking, .publicTransport, .carRental,
        .movieTheater, .theater, .fitnessCenter, .laundry, .amusementPark, .museum, .zoo, .aquarium,
    ]

    /// The list radius. The PRD's "about 100 m" is used for "Which card here?".
    static let listRadius: CLLocationDistance = 200
    static let hereRadius: CLLocationDistance = 100
    /// "Search this area" after dragging the map.
    static let areaRadius: CLLocationDistance = 300
    /// Pins on the Map tab.
    static let mapLimit = 12

    static func search(around location: CLLocation, radius: CLLocationDistance = listRadius, limit: Int = 5, offline: Bool) async throws -> [Place] {
        guard !offline else { throw SearchError.offline }
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: payingCategories)
        let response: MKLocalSearch.Response
        do {
            if let code = UITestSetup.mapKitError { throw MKError(code) }
            response = try await MKLocalSearch(request: request).start()
        } catch {
            // MapKit reports "no places here" as an error.
            if let problem = SearchError(lookupError: error) { throw problem }
            return []
        }
        let places = response.mapItems.compactMap { item -> Place? in
            guard let name = item.name else { return nil }
            let c = item.placemark.coordinate
            let d = location.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
            return Place(name: name, latitude: c.latitude, longitude: c.longitude, distance: d, poiCategory: item.pointOfInterestCategory)
        }
        return Array(places.sorted { $0.distance < $1.distance }.prefix(limit))
    }
}

extension AppData {
    /// Category for a nearby place: remembered choice, brand, MapKit, general.
    func resolve(_ place: NearbySearch.Place) -> PlaceCategoryMapper.Resolution {
        PlaceCategoryMapper.resolve(name: place.name, poi: place.poiCategory,
                                    rememberedCategory: placeCategories[place.key], engine: engine)
    }

    func answer(for place: NearbySearch.Place) -> (Answer?, PlaceCategoryMapper.Resolution) {
        let r = resolve(place)
        let ctx = PurchaseContext(category: r.category, merchant: place.name, channel: .inStore)
        // Brand matches and remembered choices are still MapKit-identified places.
        return (answer(for: ctx, likely: r.source != .remembered), r)
    }
}
