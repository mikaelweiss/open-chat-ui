import CoreLocation
import Foundation
import MapKit
import OpenChatUI

// MARK: - Search

/// Finds places for a text query. `AppleMapsPlaceSearch` uses on-device `MKLocalSearch`.
public protocol PlaceSearchProvider: Sendable {
    func search(query: String, near: GeoCoordinate?, limit: Int) async throws -> [PlaceListPayload.Place]
}

/// Place search with Apple Maps. Needs no API key or location permission.
public struct AppleMapsPlaceSearch: PlaceSearchProvider {
    /// Search radius around `near`, in meters.
    public var radiusMeters: Double

    public init(radiusMeters: Double = 8_000) {
        self.radiusMeters = radiusMeters
    }

    public func search(query: String, near: GeoCoordinate?, limit: Int) async throws -> [PlaceListPayload.Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.pointOfInterest, .address]
        if let near, near.isValid {
            request.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude),
                latitudinalMeters: radiusMeters,
                longitudinalMeters: radiusMeters
            )
        }
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.prefix(max(limit, 1)).enumerated().map { index, item in
            let coordinate = item.location.coordinate
            return PlaceListPayload.Place(
                id: "search_\(index)",
                name: item.name ?? query,
                category: item.pointOfInterestCategory.map { PlaceText.categoryName($0.rawValue) },
                address: item.address?.shortAddress ?? item.address?.fullAddress,
                coordinate: GeoCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude),
                websiteURL: item.url
            )
        }
    }
}

/// Text helpers shared by the map and place cards. Pure so they can be tested.
public enum PlaceText {
    /// `"1 place"`, `"3 places"`.
    public static func countLabel(_ count: Int) -> String {
        count == 1 ? "1 place" : "\(count) places"
    }

    /// `"Fall colors · Seasonal road"` from highlights, or the category and rating when there are none.
    public static func tagLine(for place: PlaceListPayload.Place) -> String? {
        let highlights = (place.highlights ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var parts = highlights
        if parts.isEmpty {
            if let category = place.category, !category.isEmpty { parts.append(category) }
            if let rating = place.rating, rating.isFinite, rating > 0 {
                parts.append("\(rating.formatted(.number.precision(.fractionLength(1)))) stars")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Turns `MKPOICategoryNationalPark` into `"National park"`.
    static func categoryName(_ rawValue: String) -> String {
        let trimmed = rawValue.hasPrefix("MKPOICategory") ? String(rawValue.dropFirst("MKPOICategory".count)) : rawValue
        var words: [String] = []
        var current = ""
        for character in trimmed {
            if character.isUppercase, !current.isEmpty {
                words.append(current)
                current = String(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current) }
        let sentence = words.map { $0.lowercased() }.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    /// An Apple Maps link that works on every platform, so no deprecated placemark APIs are needed.
    public static func appleMapsURL(name: String, coordinate: GeoCoordinate?, address: String? = nil) -> URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        var items: [URLQueryItem] = [URLQueryItem(name: "q", value: name)]
        if let coordinate, coordinate.isValid {
            items.append(URLQueryItem(name: "ll", value: "\(coordinate.latitude),\(coordinate.longitude)"))
        } else if let address, !address.isEmpty {
            items.append(URLQueryItem(name: "address", value: address))
        }
        components?.queryItems = items
        return components?.url
    }
}

/// The visible region for a map card: the payload's center and span, or one that fits every pin.
public enum MapRegionMath {
    public static let minimumSpan = 0.005
    public static let defaultSpan = 0.05

    public static func region(for payload: MapPayload) -> (center: GeoCoordinate, spanDegrees: Double)? {
        let pins = payload.pins.map(\.coordinate).filter(\.isValid)
        if let center = payload.center, center.isValid {
            let span = payload.spanDegrees.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? fittedSpan(pins) ?? defaultSpan
            return (center, max(span, minimumSpan))
        }
        guard !pins.isEmpty else { return nil }
        let latitudes = pins.map(\.latitude)
        let longitudes = pins.map(\.longitude)
        let center = GeoCoordinate(
            latitude: ((latitudes.min() ?? 0) + (latitudes.max() ?? 0)) / 2,
            longitude: ((longitudes.min() ?? 0) + (longitudes.max() ?? 0)) / 2
        )
        let span = payload.spanDegrees.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? fittedSpan(pins) ?? defaultSpan
        return (center, max(span, minimumSpan))
    }

    static func fittedSpan(_ pins: [GeoCoordinate]) -> Double? {
        guard pins.count > 1 else { return nil }
        let latitudeRange = (pins.map(\.latitude).max() ?? 0) - (pins.map(\.latitude).min() ?? 0)
        let longitudeRange = (pins.map(\.longitude).max() ?? 0) - (pins.map(\.longitude).min() ?? 0)
        return min(max(latitudeRange, longitudeRange) * 1.6, 90)
    }
}

// MARK: - Arguments

/// What the model sends. Flat coordinates and optional IDs are easier for models than the stored payloads.
struct MapToolArguments: Decodable {
    struct Pin: Decodable {
        var title: String
        var subtitle: String?
        var latitude: Double
        var longitude: Double
    }

    var title: String?
    var query: String?
    var near: GeoCoordinate?
    var spanDegrees: Double?
    var pins: [Pin]?
}

struct PlaceToolArguments: Decodable {
    struct Place: Decodable {
        var name: String
        var summary: String?
        var category: String?
        var address: String?
        var latitude: Double?
        var longitude: Double?
        var rating: Double?
        var imageURL: String?
        var websiteURL: String?
        var highlights: [String]?
    }

    var title: String?
    var query: String?
    var near: GeoCoordinate?
    var places: [Place]?
}

enum MapsArguments {
    static func webURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }

    static func coordinate(_ latitude: Double?, _ longitude: Double?) -> GeoCoordinate? {
        guard let latitude, let longitude else { return nil }
        let coordinate = GeoCoordinate(latitude: latitude, longitude: longitude)
        return coordinate.isValid ? coordinate : nil
    }

    static let nearSchema = JSONSchemaValue.object(
        properties: ["latitude": .number(), "longitude": .number()],
        required: ["latitude", "longitude"],
        description: "Search around this point."
    )
}

// MARK: - Capabilities

/// A map with pins, from given coordinates or an on-device Apple Maps search.
public struct MapsCapability: ChatCapability {
    public static let toolName = "show_map"
    public static let maximumPins = 25

    public let id = CapabilityID.map
    public let displayName = "Maps"
    public let systemImage = "map"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow
    public var searchProvider: (any PlaceSearchProvider)?

    public init(searchProvider: (any PlaceSearchProvider)? = AppleMapsPlaceSearch()) {
        self.searchProvider = searchProvider
    }

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.toolName,
                description: "Show a map with pins. Pass pins with coordinates, or a search query to find places with Apple Maps.",
                parameters: .object(
                    properties: [
                        "title": .string(description: "Short map title, for example \"Coffee near Pike Place\"."),
                        "query": .string(description: "What to search for when you don't have coordinates."),
                        "near": MapsArguments.nearSchema,
                        "spanDegrees": .number(description: "Visible height of the map in degrees of latitude."),
                        "pins": .array(items: .object(
                            properties: [
                                "title": .string(),
                                "subtitle": .string(),
                                "latitude": .number(),
                                "longitude": .number()
                            ],
                            required: ["title", "latitude", "longitude"]
                        ))
                    ],
                    required: ["title"]
                )
            )
        ]
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let arguments = try? ToolArguments(argumentsJSON).decode(MapToolArguments.self) else {
            return .failure("The map details were incomplete, so no map was shown.")
        }
        var pins = (arguments.pins ?? []).enumerated().compactMap { index, pin -> MapPayload.Pin? in
            guard let coordinate = MapsArguments.coordinate(pin.latitude, pin.longitude) else { return nil }
            return MapPayload.Pin(id: "pin_\(index)", title: pin.title, subtitle: pin.subtitle, coordinate: coordinate)
        }
        let title = arguments.title ?? arguments.query ?? "Map"
        if pins.isEmpty, let query = arguments.query {
            guard let searchProvider else {
                return .failure("Place search isn't available in this app. Send coordinates instead.")
            }
            do {
                let places = try await searchProvider.search(query: query, near: arguments.near, limit: Self.maximumPins)
                pins = places.compactMap { place in
                    place.coordinate.map { MapPayload.Pin(id: place.id, title: place.name, subtitle: place.address, coordinate: $0) }
                }
            } catch {
                OpenChatLog(category: "Maps").error("Map search failed: \(error)")
                return .failure("Apple Maps search didn't return results. Try a different search.")
            }
        }
        guard !pins.isEmpty else {
            return .failure("No places were found to show on the map.")
        }
        let payload = MapPayload(title: title, center: arguments.near, spanDegrees: arguments.spanDegrees, pins: Array(pins.prefix(Self.maximumPins)))
        let names = payload.pins.map(\.title).joined(separator: ", ")
        return .card(capabilityID: id, title: title, payload: payload, summary: "Showed \(PlaceText.countLabel(payload.pins.count)): \(names)")
    }
}

/// A curated list of places with descriptions and highlights.
public struct PlaceListCapability: ChatCapability {
    public static let toolName = "show_places"
    public static let maximumPlaces = 12

    public let id = CapabilityID.placeList
    public let displayName = "Place lists"
    public let systemImage = "list.star"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow
    public var searchProvider: (any PlaceSearchProvider)?

    public init(searchProvider: (any PlaceSearchProvider)? = AppleMapsPlaceSearch()) {
        self.searchProvider = searchProvider
    }

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.toolName,
                description: "Show a list of recommended places with a short description and highlights for each. Pass places, or a search query to find them with Apple Maps.",
                parameters: .object(
                    properties: [
                        "title": .string(description: "List title, for example \"Scenic drives near Denver\"."),
                        "query": .string(description: "What to search for when you don't have place details."),
                        "near": MapsArguments.nearSchema,
                        "places": .array(items: .object(
                            properties: [
                                "name": .string(),
                                "summary": .string(description: "One or two sentences."),
                                "category": .string(),
                                "address": .string(),
                                "latitude": .number(),
                                "longitude": .number(),
                                "rating": .number(description: "0 to 5."),
                                "imageURL": .string(),
                                "websiteURL": .string(),
                                "highlights": .array(items: .string(), description: "Two or three short tags, for example \"Fall colors\".")
                            ],
                            required: ["name"]
                        ))
                    ],
                    required: ["title"]
                )
            )
        ]
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let arguments = try? ToolArguments(argumentsJSON).decode(PlaceToolArguments.self) else {
            return .failure("The place details were incomplete, so no list was shown.")
        }
        var places = (arguments.places ?? []).enumerated().map { index, place in
            PlaceListPayload.Place(
                id: "place_\(index)",
                name: place.name,
                summary: place.summary,
                category: place.category,
                address: place.address,
                coordinate: MapsArguments.coordinate(place.latitude, place.longitude),
                rating: place.rating.flatMap { $0.isFinite ? min(max($0, 0), 5) : nil },
                imageURL: MapsArguments.webURL(place.imageURL),
                websiteURL: MapsArguments.webURL(place.websiteURL),
                highlights: place.highlights
            )
        }
        let title = arguments.title ?? arguments.query ?? "Places"
        if places.isEmpty, let query = arguments.query {
            guard let searchProvider else {
                return .failure("Place search isn't available in this app. Send place details instead.")
            }
            do {
                places = try await searchProvider.search(query: query, near: arguments.near, limit: Self.maximumPlaces)
            } catch {
                OpenChatLog(category: "Maps").error("Place search failed: \(error)")
                return .failure("Apple Maps search didn't return results. Try a different search.")
            }
        }
        guard !places.isEmpty else {
            return .failure("No places were found to show.")
        }
        let payload = PlaceListPayload(title: title, places: Array(places.prefix(Self.maximumPlaces)))
        return .card(capabilityID: id, title: title, payload: payload, summary: "Showed \(PlaceText.countLabel(payload.places.count))")
    }
}

extension CapabilityViewRegistry {
    /// Renders map and place list cards. Pass `nil` to turn off Apple Maps search.
    @discardableResult
    public func registerMaps(searchProvider: (any PlaceSearchProvider)? = AppleMapsPlaceSearch()) -> [any ChatCapability] {
        registerCard(capabilityID: CapabilityID.map, payload: MapPayload.self) { payload, _, context in
            MapCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.placeList, payload: PlaceListPayload.self) { payload, _, context in
            PlaceListCardView(payload: payload, context: context)
        }
        return [MapsCapability(searchProvider: searchProvider), PlaceListCapability(searchProvider: searchProvider)]
    }
}
