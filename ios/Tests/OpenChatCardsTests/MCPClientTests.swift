import Foundation
import Testing
import OpenChatUI
@testable import OpenChatMCP

@Suite("MCP client")
struct MCPClientTests {
    private static let serverURL = URL(string: "https://mcp.example.com/mcp")!

    @Test("Requests are JSON-RPC 2.0 with an id, method, and params")
    func requestBody() throws {
        let body = try #require(JSONValue.parse(MCPClient.makeRequestBody(id: 7, method: "tools/call", params: ["name": "search"])))
        #expect(body["jsonrpc"] == "2.0")
        #expect(body["id"] == 7)
        #expect(body["method"] == "tools/call")
        #expect(body["params"]?["name"] == "search")

        let notification = try #require(JSONValue.parse(MCPClient.makeNotificationBody(method: "notifications/initialized", params: nil)))
        #expect(notification["id"] == nil)
        #expect(notification["params"] == nil)
    }

    @Test("A plain JSON response returns the result for the matching id")
    func parsesJSON() throws {
        let data = Data(#"{"jsonrpc":"2.0","id":3,"result":{"ok":true}}"#.utf8)
        let result = try MCPClient.parseResponse(data, contentType: "application/json", expectedID: 3)
        #expect(result["ok"] == true)
    }

    @Test("An SSE response skips notifications and other ids")
    func parsesSSE() throws {
        let stream = """
        event: message
        data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":1}}

        data: {"jsonrpc":"2.0","id":4,"result":{"value":"wrong"}}

        data: {"jsonrpc":"2.0","id":5,"result":{"value":"right"}}

        """
        let result = try MCPClient.parseResponse(Data(stream.utf8), contentType: "text/event-stream; charset=utf-8", expectedID: 5)
        #expect(result["value"] == "right")
    }

    @Test("String ids and batch responses match too")
    func matchesStringIDsInBatches() throws {
        let data = Data(#"[{"jsonrpc":"2.0","id":"1","result":{"n":1}},{"jsonrpc":"2.0","id":"2","result":{"n":2}}]"#.utf8)
        let result = try MCPClient.parseResponse(data, contentType: "application/json", expectedID: 2)
        #expect(result["n"] == 2)
    }

    @Test("JSON-RPC errors become tool failures with details kept for logs")
    func mapsErrors() {
        let data = Data(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"Unknown tool"}}"#.utf8)
        do {
            _ = try MCPClient.parseResponse(data, contentType: "application/json", expectedID: 1)
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == .toolFailed)
            #expect(error.diagnosticMessage.contains("-32602"))
            #expect(!error.userMessage.contains("Unknown tool"))
        } catch {
            Issue.record("Unexpected error type")
        }
    }

    @Test("Missing ids and non-JSON bodies are invalid responses")
    func invalidResponses() {
        let other = Data(#"{"jsonrpc":"2.0","id":9,"result":{}}"#.utf8)
        #expect(throws: ChatError.self) { try MCPClient.parseResponse(other, contentType: "application/json", expectedID: 1) }
        #expect(throws: ChatError.self) { try MCPClient.parseResponse(Data("<html>".utf8), contentType: "text/html", expectedID: 1) }
    }

    @Test("The session id from initialize is sent on later requests with the protocol version")
    func sessionHeaders() async throws {
        let http = MockHTTPClient(handler: Self.server(tools: [["name": "search", "inputSchema": ["type": "object"]]]))
        let client = MCPClient(serverURL: Self.serverURL, httpClient: http)
        let tools = try await client.listTools()
        #expect(tools.map(\.name) == ["search"])

        let requests = http.requests
        #expect(requests.map { $0.jsonBody?["method"]?.stringValue } == ["initialize", "notifications/initialized", "tools/list"])
        #expect(requests[0].value(forHTTPHeaderField: "Mcp-Session-Id") == nil)
        #expect(requests[0].value(forHTTPHeaderField: "Accept") == "application/json, text/event-stream")
        #expect(requests[2].value(forHTTPHeaderField: "Mcp-Session-Id") == "session-123")
        #expect(requests[2].value(forHTTPHeaderField: "MCP-Protocol-Version") == MCPClient.protocolVersion)
    }

    @Test("tools/list follows nextCursor across pages")
    func pagination() async throws {
        let http = MockHTTPClient { request in
            let body = request.jsonBody
            let id = body?["id"] ?? .null
            switch body?["method"]?.stringValue {
            case "initialize":
                return Self.reply(id: id, result: ["protocolVersion": .string(MCPClient.protocolVersion), "serverInfo": ["name": "Example"]])
            case "tools/list":
                if body?["params"]?["cursor"] == "page2" {
                    return Self.reply(id: id, result: ["tools": [["name": "second"]]])
                }
                return Self.reply(id: id, result: ["tools": [["name": "first"], ["title": "Missing a name"]], "nextCursor": "page2"])
            default:
                return MockHTTPResponse(status: 202)
            }
        }
        let tools = try await MCPClient(serverURL: Self.serverURL, httpClient: http).listTools()
        #expect(tools.map(\.name) == ["first", "second"])
    }

    // MARK: Helpers

    static func reply(id: JSONValue, result: JSONValue) -> MockHTTPResponse {
        MockHTTPResponse(
            headers: ["Content-Type": "application/json", "Mcp-Session-Id": "session-123"],
            text: JSONValue.object(["jsonrpc": "2.0", "id": id, "result": result]).jsonString()
        )
    }

    static func server(tools: [JSONValue], callResult: JSONValue = ["content": [["type": "text", "text": "Done"]]], resource: JSONValue? = nil) -> MockHTTPClient.Handler {
        { request in
            let body = request.jsonBody
            let id = body?["id"] ?? .null
            switch body?["method"]?.stringValue {
            case "initialize":
                return reply(id: id, result: ["protocolVersion": .string(MCPClient.protocolVersion), "serverInfo": ["name": "Example", "version": "1.0"]])
            case "tools/list":
                return reply(id: id, result: ["tools": .array(tools)])
            case "tools/call":
                return reply(id: id, result: callResult)
            case "resources/read":
                return reply(id: id, result: ["contents": .array(resource.map { [$0] } ?? [])])
            default:
                return MockHTTPResponse(status: 202)
            }
        }
    }
}

@Suite("MCP connector capability")
struct MCPConnectorCapabilityTests {
    private static let serverURL = URL(string: "https://mcp.example.com/mcp")!

    @Test("Tool names are namespaced, sanitized, and at most 64 characters")
    func namespacing() {
        #expect(MCPConnectorCapability.namespacedName(serverID: "notes", toolName: "search") == "notes__search")
        #expect(MCPConnectorCapability.namespacedName(serverID: "my server", toolName: "files.read/all") == "my_server__files_read_all")
        #expect(MCPConnectorCapability.namespacedName(serverID: "café", toolName: "x") == "caf___x")
        let long = MCPConnectorCapability.namespacedName(serverID: "s", toolName: String(repeating: "t", count: 100))
        #expect(long.count == 64)
    }

    @Test("UI resource URIs are read from both _meta shapes")
    func uiResourceURI() {
        let flat = MCPTool(name: "a", meta: ["ui/resourceUri": "ui://app/flat"])
        let nested = MCPTool(name: "b", meta: ["ui": ["resourceUri": "ui://app/nested"]])
        let none = MCPTool(name: "c", meta: ["other": "value"])
        #expect(flat.uiResourceURI == "ui://app/flat")
        #expect(nested.uiResourceURI == "ui://app/nested")
        #expect(none.uiResourceURI == nil)
    }

    @Test("Tools decode from the server's JSON, including _meta and a missing schema")
    func decodesTool() throws {
        let json: JSONValue = ["name": "show_board", "title": "Show board", "_meta": ["ui": ["resourceUri": "ui://board"]]]
        let tool = try PayloadCoding.decode(MCPTool.self, from: json)
        #expect(tool.displayTitle == "Show board")
        #expect(tool.uiResourceURI == "ui://board")
        #expect(tool.inputSchema == MCPTool.emptySchema)
    }

    @Test("A tool set to Never is refused without contacting the server")
    func neverPolicyRefuses() async throws {
        let http = MockHTTPClient(handler: MCPClientTests.server(tools: []))
        let client = MCPClient(serverURL: Self.serverURL, httpClient: http)
        let name = MCPConnectorCapability.namespacedName(serverID: "notes", toolName: "delete_note")
        let capability = MCPConnectorCapability(
            serverID: "notes",
            serverName: "Notes",
            client: client,
            tools: [MCPTool(name: "delete_note", title: "Delete note")],
            policies: [name: .never]
        )
        let result = try await capability.execute(toolName: name, argumentsJSON: "{}", context: CapabilityContext(conversationID: UUID()))
        #expect(result.isError)
        #expect(http.requests.isEmpty)
        #expect(capability.connectorDescriptor.policy(forTool: name) == .never)
        #expect(capability.connectorDescriptor.kind == .remoteMCP)
    }

    @Test("Approval summaries name the tool and the server")
    func approvalSummary() {
        let client = MCPClient(serverURL: Self.serverURL, httpClient: MockHTTPClient(handler: MCPClientTests.server(tools: [])))
        let capability = MCPConnectorCapability(serverID: "notes", serverName: "Notes", client: client, tools: [MCPTool(name: "search", title: "Search notes")])
        #expect(capability.approvalSummary(toolName: "notes__search", argumentsJSON: "{}") == "Use \"Search notes\" on Notes")
        #expect(capability.policy(forTool: "notes__search") == .ask)
        #expect(capability.tools.map(\.name) == ["notes__search"])
    }

    @Test("Tools with a UI resource return an MCP App card")
    func attachesAppArtifact() async throws {
        let tool: JSONValue = ["name": "board", "title": "Task board", "_meta": ["ui/resourceUri": "ui://board"]]
        let resource: JSONValue = ["uri": "ui://board", "mimeType": "text/html;profile=mcp-app", "text": "<p>Board</p>"]
        let http = MockHTTPClient(handler: MCPClientTests.server(tools: [tool], resource: resource))
        let client = MCPClient(serverURL: Self.serverURL, httpClient: http)
        let capability = try await MCPConnectorCapability.connect(serverID: "tasks", displayName: "Tasks", client: client)
        let result = try await capability.execute(toolName: "tasks__board", argumentsJSON: "", context: CapabilityContext(conversationID: UUID()))
        #expect(!result.isError)
        #expect(result.output == "Done")
        let artifact = try #require(result.artifacts.first)
        #expect(artifact.capabilityID == MCPConnectorCapability.appCapabilityID)
        #expect(artifact.kind == .inlineWidget)
        #expect(artifact.storage == .inline("<p>Board</p>"))
        let payload = try artifact.decodePayload(MCPAppPayload.self)
        #expect(payload.serverID == "tasks")
        #expect(http.requests.last?.jsonBody?["params"]?["uri"] == "ui://board")
    }

    @Test("MCP App HTML gets the CSP before any script, even with tricky head tags", arguments: [
        "<html><head title=\">\"><script>evil()</script></head>",
        "<html>\u{00A0}<head><script>evil()</script>",
        "<ht<!doctype x>ml><head><script>evil()</script>"
    ])
    func appCSPInjection(html: String) throws {
        let result = MCPAppSandbox.inject(into: html)
        #expect(result.hasPrefix("<head><meta http-equiv=\"Content-Security-Policy\""))
        let metaRange = try #require(result.range(of: "Content-Security-Policy"))
        let scriptRange = try #require(result.range(of: "<script>"))
        #expect(metaRange.lowerBound < scriptRange.lowerBound)
    }

    @Test("Server failures return plain language without technical details")
    func serverFailure() async throws {
        let http = MockHTTPClient { _ in MockHTTPResponse(status: 500, text: "Internal stack trace") }
        let client = MCPClient(serverURL: Self.serverURL, httpClient: http)
        let capability = MCPConnectorCapability(serverID: "notes", serverName: "Notes", client: client, tools: [MCPTool(name: "search")])
        let result = try await capability.execute(toolName: "notes__search", argumentsJSON: "{}", context: CapabilityContext(conversationID: UUID()))
        #expect(result.isError)
        #expect(!result.output.contains("500"))
        #expect(!result.output.contains("stack trace"))
    }
}
