import Foundation
import OpenChatModels

/// What the server reported during `initialize`.
public struct MCPServerInfo: Sendable, Hashable {
    public var name: String
    public var version: String?
    public var protocolVersion: String
    /// Usage guidance the server offers for the model.
    public var instructions: String?

    public init(name: String, version: String? = nil, protocolVersion: String, instructions: String? = nil) {
        self.name = name
        self.version = version
        self.protocolVersion = protocolVersion
        self.instructions = instructions
    }
}

/// A tool advertised by `tools/list`.
public struct MCPTool: Sendable, Hashable, Codable {
    public var name: String
    public var title: String?
    public var description: String?
    public var inputSchema: JSONValue
    public var annotations: JSONValue?
    public var meta: JSONValue?

    enum CodingKeys: String, CodingKey {
        case name
        case title
        case description
        case inputSchema
        case annotations
        case meta = "_meta"
    }

    public init(name: String, title: String? = nil, description: String? = nil, inputSchema: JSONValue = MCPTool.emptySchema, annotations: JSONValue? = nil, meta: JSONValue? = nil) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.annotations = annotations
        self.meta = meta
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        inputSchema = try container.decodeIfPresent(JSONValue.self, forKey: .inputSchema) ?? Self.emptySchema
        annotations = try container.decodeIfPresent(JSONValue.self, forKey: .annotations)
        meta = try container.decodeIfPresent(JSONValue.self, forKey: .meta)
    }

    public static let emptySchema: JSONValue = ["type": "object", "properties": .object([:])]

    /// The human-readable name: `title`, then `annotations.title`, then `name`.
    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let title = annotations?["title"]?.stringValue, !title.isEmpty { return title }
        return name
    }

    /// The MCP Apps UI resource, from `_meta["ui/resourceUri"]` or `_meta.ui.resourceUri`.
    public var uiResourceURI: String? {
        if let uri = meta?["ui/resourceUri"]?.stringValue, !uri.isEmpty { return uri }
        if let uri = meta?["ui"]?["resourceUri"]?.stringValue, !uri.isEmpty { return uri }
        return nil
    }
}

/// Contents returned by `resources/read`, or embedded in a tool result.
public struct MCPResourceContents: Sendable, Hashable, Codable {
    public var uri: String
    public var mimeType: String?
    public var text: String?
    /// Base64-encoded binary contents.
    public var blob: String?

    public init(uri: String, mimeType: String? = nil, text: String? = nil, blob: String? = nil) {
        self.uri = uri
        self.mimeType = mimeType
        self.text = text
        self.blob = blob
    }

    /// Text contents, decoding a UTF-8 blob when there's no text.
    public var textValue: String? {
        if let text { return text }
        return blob.flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Whether the contents are HTML, including MCP Apps' `text/html;profile=mcp-app`.
    public var isHTML: Bool {
        mimeType?.lowercased().hasPrefix("text/html") ?? false
    }
}

/// One item in a tool result's `content` array.
public struct MCPContentBlock: Sendable, Hashable, Codable {
    /// `text`, `image`, `audio`, `resource`, or `resource_link`.
    public var type: String
    public var text: String?
    /// Base64 data for images and audio.
    public var data: String?
    public var mimeType: String?
    public var uri: String?
    public var resource: MCPResourceContents?

    public init(type: String, text: String? = nil, data: String? = nil, mimeType: String? = nil, uri: String? = nil, resource: MCPResourceContents? = nil) {
        self.type = type
        self.text = text
        self.data = data
        self.mimeType = mimeType
        self.uri = uri
        self.resource = resource
    }
}

/// The result of `tools/call`.
public struct MCPToolResult: Sendable, Hashable, Codable {
    public var content: [MCPContentBlock]
    public var structuredContent: JSONValue?
    public var isError: Bool

    enum CodingKeys: String, CodingKey {
        case content
        case structuredContent
        case isError
    }

    public init(content: [MCPContentBlock] = [], structuredContent: JSONValue? = nil, isError: Bool = false) {
        self.content = content
        self.structuredContent = structuredContent
        self.isError = isError
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = try container.decodeIfPresent([MCPContentBlock].self, forKey: .content) ?? []
        structuredContent = try container.decodeIfPresent(JSONValue.self, forKey: .structuredContent)
        isError = try container.decodeIfPresent(Bool.self, forKey: .isError) ?? false
    }

    /// Text sent back to the model: text blocks, embedded text resources, then structured content.
    public var textOutput: String {
        var pieces: [String] = []
        for block in content {
            switch block.type {
            case "text":
                if let text = block.text { pieces.append(text) }
            case "resource":
                if let text = block.resource?.text { pieces.append(text) }
            case "resource_link":
                if let uri = block.uri { pieces.append("Resource: \(uri)") }
            case "image":
                pieces.append("[Image]")
            case "audio":
                pieces.append("[Audio]")
            default:
                continue
            }
        }
        if pieces.isEmpty, let structuredContent {
            return structuredContent.jsonString()
        }
        return pieces.joined(separator: "\n\n")
    }
}

/// Payload of an MCP App artifact: HTML UI returned with a tool result.
public struct MCPAppPayload: Sendable, Hashable, Codable {
    public var title: String
    public var html: String
    public var serverID: String
    public var serverName: String?

    public init(title: String, html: String, serverID: String, serverName: String? = nil) {
        self.title = title
        self.html = html
        self.serverID = serverID
        self.serverName = serverName
    }
}
