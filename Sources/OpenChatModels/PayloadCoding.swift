import Foundation

/// Converts capability payloads to and from `JSONValue` and tool-argument JSON.
///
/// Encoding uses Foundation's default date format so payloads match recorded fixtures.
/// Decoding accepts that format and ISO 8601 strings, since models write dates as text.
public enum PayloadCoding {
    public static func encode<T: Encodable>(_ payload: T) -> JSONValue {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload), let value = JSONValue.parse(data) else { return .null }
        return value
    }

    public static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        try decode(type, from: Data(value.jsonString().utf8))
    }

    public static func decode<T: Decodable>(_ type: T.Type, fromJSON text: String) throws -> T {
        try decode(type, from: Data(text.utf8))
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try makeDecoder().decode(type, from: data)
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: seconds)
            }
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized date")
            }
            return date
        }
        return decoder
    }

    /// Parses ISO 8601 date-times (with or without fractional seconds) and plain `yyyy-MM-dd` dates.
    public static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = try? Date(trimmed, strategy: .iso8601) { return date }
        if let date = try? Date(trimmed, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        if let date = try? Date(trimmed, strategy: Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash)) { return date }
        return nil
    }
}

extension ArtifactItem {
    /// An inline card artifact rendered by the module that registered `capabilityID`.
    public static func card<T: Encodable>(capabilityID: String, title: String, payload: T, id: String = UUID().uuidString) -> ArtifactItem {
        let json = PayloadCoding.encode(payload)
        return ArtifactItem(
            id: id,
            kind: .inlineWidget,
            title: title,
            mimeType: "application/json",
            storage: .inline(json.jsonString()),
            capabilityID: capabilityID,
            payload: json
        )
    }

    /// Decodes `payload`, falling back to inline JSON storage.
    public func decodePayload<T: Decodable>(_ type: T.Type) throws -> T {
        if let payload {
            return try PayloadCoding.decode(type, from: payload)
        }
        if case .inline(let text) = storage {
            return try PayloadCoding.decode(type, fromJSON: text)
        }
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Artifact has no payload"))
    }
}

