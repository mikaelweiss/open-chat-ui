import Foundation

/// A typed builder for the JSON Schema subset used by function tools.
public indirect enum JSONSchemaValue: Sendable, Hashable, Codable {
    case object(properties: [String: JSONSchemaValue], required: [String] = [], description: String? = nil)
    case string(description: String? = nil, enumValues: [String]? = nil)
    case number(description: String? = nil)
    case integer(description: String? = nil)
    case boolean(description: String? = nil)
    case array(items: JSONSchemaValue, description: String? = nil)
    /// Escape hatch for schema features the typed cases do not model.
    case raw(JSONValue)

    public var jsonValue: JSONValue {
        switch self {
        case .object(let properties, let required, let description):
            var object: [String: JSONValue] = [
                "type": "object",
                "properties": .object(properties.mapValues(\.jsonValue)),
                "additionalProperties": false
            ]
            object["required"] = .array(required.map(JSONValue.string))
            if let description { object["description"] = .string(description) }
            return .object(object)
        case .string(let description, let enumValues):
            var object: [String: JSONValue] = ["type": "string"]
            if let description { object["description"] = .string(description) }
            if let enumValues { object["enum"] = .array(enumValues.map(JSONValue.string)) }
            return .object(object)
        case .number(let description):
            return Self.primitive("number", description)
        case .integer(let description):
            return Self.primitive("integer", description)
        case .boolean(let description):
            return Self.primitive("boolean", description)
        case .array(let items, let description):
            var object: [String: JSONValue] = ["type": "array", "items": items.jsonValue]
            if let description { object["description"] = .string(description) }
            return .object(object)
        case .raw(let value):
            return value
        }
    }

    private static func primitive(_ type: String, _ description: String?) -> JSONValue {
        var object: [String: JSONValue] = ["type": .string(type)]
        if let description { object["description"] = .string(description) }
        return .object(object)
    }

    public init(from decoder: any Decoder) throws {
        self = .raw(try JSONValue(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try jsonValue.encode(to: encoder)
    }
}

/// A function tool exposed to the model.
public struct ChatToolDefinition: Sendable, Hashable, Codable, Identifiable {
    public var name: String
    public var description: String
    public var parameters: JSONSchemaValue
    public var strict: Bool
    /// The tool only reads data and changes nothing, which lets connectors set read access apart
    /// from write access.
    public var isReadOnly: Bool

    public var id: String { name }

    public init(name: String, description: String, parameters: JSONSchemaValue = .object(properties: [:]), strict: Bool = false, isReadOnly: Bool = false) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.strict = strict
        self.isReadOnly = isReadOnly
    }

    /// A copy marked as only reading data.
    public func readOnly() -> ChatToolDefinition {
        var copy = self
        copy.isReadOnly = true
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case name, description, parameters, strict, isReadOnly
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            description: try container.decode(String.self, forKey: .description),
            parameters: try container.decodeIfPresent(JSONSchemaValue.self, forKey: .parameters) ?? .object(properties: [:]),
            strict: try container.decodeIfPresent(Bool.self, forKey: .strict) ?? false,
            isReadOnly: try container.decodeIfPresent(Bool.self, forKey: .isReadOnly) ?? false
        )
    }
}
