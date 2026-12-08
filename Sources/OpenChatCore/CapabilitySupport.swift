import Foundation
import OpenChatModels

extension CapabilityResult {
    /// A result that shows `payload` as a card and tells the model what was shown.
    public static func card<T: Encodable>(capabilityID: String, title: String, payload: T, summary: String? = nil) -> CapabilityResult {
        let artifact = ArtifactItem.card(capabilityID: capabilityID, title: title, payload: payload)
        var output: [String: JSONValue] = ["status": "shown", "title": .string(title)]
        if let summary { output["summary"] = .string(summary) }
        return CapabilityResult(output: JSONValue.object(output).jsonString(), artifacts: [artifact])
    }

    /// Structured JSON output for the model.
    public static func json(_ value: JSONValue, artifacts: [ArtifactItem] = []) -> CapabilityResult {
        CapabilityResult(output: value.jsonString(), artifacts: artifacts)
    }

    /// A failure the model can read and relay. `message` must be plain language with no technical detail.
    public static func failure(_ message: String) -> CapabilityResult {
        CapabilityResult(output: JSONValue.object(["error": .string(message)]).jsonString(), isError: true)
    }
}

/// Reads tool arguments without throwing on malformed JSON.
public struct ToolArguments: Sendable {
    public let value: JSONValue

    public init(_ json: String) {
        value = JSONValue.parse(json) ?? .object([:])
    }

    public func string(_ key: String) -> String? {
        guard let text = value[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    public func int(_ key: String) -> Int? {
        if let number = value[key]?.intValue { return number }
        return string(key).flatMap(Int.init)
    }

    public func double(_ key: String) -> Double? {
        if let number = value[key]?.doubleValue { return number }
        return string(key).flatMap(Double.init)
    }

    public func bool(_ key: String) -> Bool? {
        value[key]?.boolValue
    }

    public func date(_ key: String) -> Date? {
        string(key).flatMap(PayloadCoding.parseDate)
    }

    /// Decodes the whole argument object as a payload type.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try PayloadCoding.decode(type, from: value)
    }
}

/// Plain-language phrasing shared by connector approval summaries and tool output.
public enum CapabilityText {
    /// `"Thursday, Dec 10 at 9:00 AM"`.
    public static func dayAndTime(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let day = date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide).month(.abbreviated).day())
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
        return plainSpaces("\(day) at \(time)")
    }

    /// `"Thursday, Dec 10"`.
    public static func day(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        plainSpaces(date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide).month(.abbreviated).day()))
    }

    /// ICU puts narrow no-break spaces before "AM"/"PM"; plain spaces keep model output and logs predictable.
    static func plainSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Wraps a user-provided title in quotes, trimmed to a readable length.
    public static func quoted(_ text: String, maxLength: Int = 60) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = trimmed.count > maxLength ? String(trimmed.prefix(maxLength - 1)) + "…" : trimmed
        return "\"\(short)\""
    }
}
