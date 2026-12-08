import Foundation
import OpenChatModels
import OpenChatCore

#if canImport(WeatherKit)
import CoreLocation
import WeatherKit

/// Apple WeatherKit adapter for the weather card. Requires the WeatherKit capability on your App ID.
public struct WeatherKitDataProvider: WeatherDataProvider {
    public static let attribution = "Weather data provided by Apple Weather"

    private static let log = OpenChatLog(category: "WeatherKitDataProvider")

    public init() {}

    public func weather(for query: OpenChatCore.WeatherQuery) async throws -> WeatherPayload {
        guard let coordinate = query.coordinate, coordinate.isValid else {
            throw ChatError(.invalidRequest, diagnostic: "WeatherKit needs a valid coordinate for \(query.locationName)")
        }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let weather: Weather
        do {
            weather = try await WeatherService.shared.weather(for: location)
        } catch {
            Self.log.error("WeatherKit request failed: \(String(describing: error))")
            throw ChatError(.serverUnavailable, diagnostic: "WeatherKit: \(String(describing: error))")
        }

        let unit = query.unit
        let current = weather.currentWeather
        let days = Array(weather.dailyForecast.forecast.prefix(max(0, query.dayCount)))
        let now = Date()
        let hours = weather.hourlyForecast.forecast
            .filter { $0.date >= now.addingTimeInterval(-3_600) }
            .prefix(max(0, query.hourCount))

        return WeatherPayload(
            locationName: query.locationName,
            unit: unit,
            current: WeatherPayload.Current(
                temperature: Self.convert(current.temperature, to: unit),
                apparentTemperature: Self.convert(current.apparentTemperature, to: unit),
                condition: current.condition.description,
                symbolName: current.symbolName,
                high: days.first.map { Self.convert($0.highTemperature, to: unit) },
                low: days.first.map { Self.convert($0.lowTemperature, to: unit) },
                humidity: current.humidity,
                windSpeed: current.wind.speed.converted(to: unit == .celsius ? .kilometersPerHour : .milesPerHour).value
            ),
            hourly: hours.map { hour in
                WeatherPayload.Hour(
                    date: hour.date,
                    temperature: Self.convert(hour.temperature, to: unit),
                    symbolName: hour.symbolName,
                    precipitationChance: hour.precipitationChance
                )
            },
            daily: days.map { day in
                WeatherPayload.Day(
                    date: day.date,
                    high: Self.convert(day.highTemperature, to: unit),
                    low: Self.convert(day.lowTemperature, to: unit),
                    symbolName: day.symbolName,
                    precipitationChance: day.precipitationChance
                )
            },
            attribution: Self.attribution
        )
    }

    private static func convert(_ measurement: Measurement<UnitTemperature>, to unit: TemperatureUnit) -> Double {
        measurement.converted(to: unit == .celsius ? .celsius : .fahrenheit).value
    }
}

#else

/// Apple WeatherKit adapter for the weather card. WeatherKit is unavailable on this platform,
/// so every request fails with a "not set up" error instead of returning made-up data.
public struct WeatherKitDataProvider: WeatherDataProvider {
    public static let attribution = "Weather data provided by Apple Weather"

    public init() {}

    public func weather(for query: OpenChatCore.WeatherQuery) async throws -> WeatherPayload {
        throw ChatError(.notConfigured, diagnostic: "WeatherKit is unavailable on this platform")
    }
}

#endif
