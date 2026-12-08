import Foundation
import OpenChatModels

public struct WeatherQuery: Sendable, Hashable {
    /// Display name for the location, for example "Lisbon".
    public var locationName: String
    public var coordinate: GeoCoordinate?
    public var unit: TemperatureUnit
    public var hourCount: Int
    public var dayCount: Int

    public init(locationName: String, coordinate: GeoCoordinate? = nil, unit: TemperatureUnit = .celsius, hourCount: Int = 12, dayCount: Int = 7) {
        self.locationName = locationName
        self.coordinate = coordinate
        self.unit = unit
        self.hourCount = hourCount
        self.dayCount = dayCount
    }
}

/// Supplies live weather to the weather card. `OpenChatWeatherKit` ships an Apple WeatherKit adapter.
public protocol WeatherDataProvider: Sendable {
    func weather(for query: WeatherQuery) async throws -> WeatherPayload
}

public struct SportsQuery: Sendable, Hashable {
    public var kind: SportsPayload.Kind
    public var league: String
    public var team: String?
    public var date: Date?

    public init(kind: SportsPayload.Kind, league: String, team: String? = nil, date: Date? = nil) {
        self.kind = kind
        self.league = league
        self.team = team
        self.date = date
    }
}

/// Supplies scores, schedules, and standings to the sports card.
public protocol SportsDataProvider: Sendable {
    func sports(for query: SportsQuery) async throws -> SportsPayload
}

/// Supplies web results for link previews and citations.
public protocol WebSearchProvider: Sendable {
    func search(_ query: String, limit: Int) async throws -> [LinkPreviewPayload]
}
