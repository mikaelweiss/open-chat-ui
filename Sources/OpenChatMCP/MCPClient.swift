import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

/// A Model Context Protocol client over Streamable HTTP (JSON-RPC 2.0).
///
/// Every request is a `POST` to `serverURL` that accepts either a JSON body or an SSE stream.
/// The session ID from `initialize` is sent on later requests along with the protocol version.
/// Failures throw `ChatError`; JSON-RPC errors map to `.toolFailed` with details for logs only.
public actor MCPClient {
    public static let protocolVersion = "2025-06-18"
    /// Upper bound on `tools/list` pages, so a misbehaving server can't loop forever.
    static let maximumToolPages = 50

    public nonisolated let serverURL: URL
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient
    private let clientName: String
    private let clientVersion: String

    private var nextRequestID = 1
    private var sessionID: String?
    private var negotiatedVersion: String?
    public private(set) var serverInfo: MCPServerInfo?

    private let log = OpenChatLog(category: "MCP.Client")

    public init(
        serverURL: URL,
        auth: any AuthProvider = ChatAuth.none,
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        clientName: String = "OpenChatUI",
        clientVersion: String = "1.0"
    ) {
        self.serverURL = serverURL
        self.auth = auth
        self.httpClient = httpClient
        self.clientName = clientName
        self.clientVersion = clientVersion
    }

    // MARK: Lifecycle

    /// Performs the `initialize` handshake and sends `notifications/initialized`.
    @discardableResult
    public func initialize() async throws -> MCPServerInfo {
        sessionID = nil
        negotiatedVersion = nil
        let params: JSONValue = [
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": ["name": .string(clientName), "version": .string(clientVersion)]
        ]
        let result = try await request("initialize", params: params)
        let version = result["protocolVersion"]?.stringValue ?? Self.protocolVersion
        negotiatedVersion = version
        let info = MCPServerInfo(
            name: result["serverInfo"]?["name"]?.stringValue ?? "",
            version: result["serverInfo"]?["version"]?.stringValue,
            protocolVersion: version,
            instructions: result["instructions"]?.stringValue
        )
        try await notify("notifications/initialized")
        serverInfo = info
        return info
    }

    // MARK: Requests

    /// Every tool the server offers, following `nextCursor` across pages. Malformed tools are skipped.
    public func listTools() async throws -> [MCPTool] {
        try await ensureInitialized()
        var tools: [MCPTool] = []
        var cursor: String?
        var pages = 0
        repeat {
            var params: [String: JSONValue] = [:]
            if let cursor { params["cursor"] = .string(cursor) }
            let result = try await request("tools/list", params: .object(params))
            for value in result["tools"]?.arrayValue ?? [] {
                do {
                    tools.append(try PayloadCoding.decode(MCPTool.self, from: value))
                } catch {
                    log.error("Skipped a malformed MCP tool: \(error)")
                }
            }
            cursor = result["nextCursor"]?.stringValue
            pages += 1
        } while cursor != nil && pages < Self.maximumToolPages
        return tools
    }

    public func callTool(name: String, arguments: JSONValue) async throws -> MCPToolResult {
        try await ensureInitialized()
        let result = try await request("tools/call", params: ["name": .string(name), "arguments": arguments])
        do {
            return try PayloadCoding.decode(MCPToolResult.self, from: result)
        } catch {
            throw ChatError(.invalidResponse, diagnostic: "MCP tools/call result failed to decode: \(error)")
        }
    }

    public func readResource(uri: String) async throws -> [MCPResourceContents] {
        try await ensureInitialized()
        let result = try await request("resources/read", params: ["uri": .string(uri)])
        do {
            return try PayloadCoding.decode([MCPResourceContents].self, from: result["contents"] ?? .array([]))
        } catch {
            throw ChatError(.invalidResponse, diagnostic: "MCP resources/read result failed to decode: \(error)")
        }
    }

    // MARK: Transport

    private func ensureInitialized() async throws {
        if serverInfo == nil {
            try await initialize()
        }
    }

    private func request(_ method: String, params: JSONValue?) async throws -> JSONValue {
        let id = nextRequestID
        nextRequestID += 1
        let urlRequest = try await makeURLRequest(body: Self.makeRequestBody(id: id, method: method, params: params))
        let (head, data) = try await httpClient.data(for: urlRequest)
        guard head.isSuccess else {
            if head.statusCode == 404, sessionID != nil {
                // The server ended the session; the next call starts a new one.
                sessionID = nil
                serverInfo = nil
            }
            throw ChatError.http(status: head.statusCode, body: String(decoding: data.prefix(8_192), as: UTF8.self), retryAfter: head.retryAfter)
        }
        if let session = head.headers["mcp-session-id"], !session.isEmpty {
            sessionID = session
        }
        return try Self.parseResponse(data, contentType: head.headers["content-type"], expectedID: id)
    }

    private func notify(_ method: String, params: JSONValue? = nil) async throws {
        let urlRequest = try await makeURLRequest(body: Self.makeNotificationBody(method: method, params: params))
        let (head, data) = try await httpClient.data(for: urlRequest)
        guard head.isSuccess else {
            throw ChatError.http(status: head.statusCode, body: String(decoding: data.prefix(8_192), as: UTF8.self), retryAfter: head.retryAfter)
        }
    }

    private func makeURLRequest(body: Data) async throws -> URLRequest {
        var headers: [String: String] = [:]
        if let sessionID { headers["Mcp-Session-Id"] = sessionID }
        if let negotiatedVersion { headers["MCP-Protocol-Version"] = negotiatedVersion }
        let request = URLRequest.jsonPost(url: serverURL, body: body, accept: "application/json, text/event-stream", headers: headers)
        return try await auth.authorize(request)
    }

    // MARK: Pure helpers

    public static func makeRequestBody(id: Int, method: String, params: JSONValue?) -> Data {
        var object: [String: JSONValue] = [
            "jsonrpc": "2.0",
            "id": .number(Double(id)),
            "method": .string(method)
        ]
        if let params { object["params"] = params }
        return Data(JSONValue.object(object).jsonString().utf8)
    }

    public static func makeNotificationBody(method: String, params: JSONValue?) -> Data {
        var object: [String: JSONValue] = ["jsonrpc": "2.0", "method": .string(method)]
        if let params { object["params"] = params }
        return Data(JSONValue.object(object).jsonString().utf8)
    }

    /// Finds the response to request `expectedID` in a JSON body (single or batch) or an SSE stream,
    /// and returns its `result`. Throws `.toolFailed` for JSON-RPC errors and `.invalidResponse` otherwise.
    public static func parseResponse(_ data: Data, contentType: String?, expectedID: Int) throws -> JSONValue {
        var messages: [JSONValue] = []
        if contentType?.lowercased().contains("text/event-stream") == true {
            var parser = SSEParser()
            var events = parser.consume(data)
            events += parser.finish()
            for event in events {
                if let value = JSONValue.parse(event.data) {
                    messages += flatten(value)
                }
            }
        } else {
            guard let value = JSONValue.parse(data) else {
                throw ChatError(.invalidResponse, diagnostic: "MCP response body was not JSON")
            }
            messages = flatten(value)
        }
        guard let message = messages.first(where: { matches($0["id"], expectedID) }) else {
            throw ChatError(.invalidResponse, diagnostic: "No MCP response matched request \(expectedID)")
        }
        if let error = message["error"] {
            let code = error["code"]?.intValue.map(String.init) ?? "unknown"
            let text = error["message"]?.stringValue ?? ""
            throw ChatError(.toolFailed, diagnostic: "MCP error \(code): \(text)")
        }
        guard let result = message["result"] else {
            throw ChatError(.invalidResponse, diagnostic: "MCP response \(expectedID) had no result")
        }
        return result
    }

    private static func flatten(_ value: JSONValue) -> [JSONValue] {
        if case .array(let batch) = value { return batch }
        return [value]
    }

    private static func matches(_ id: JSONValue?, _ expected: Int) -> Bool {
        switch id {
        case .number(let number)?: return number == Double(expected)
        case .string(let text)?: return text == String(expected)
        default: return false
        }
    }
}
