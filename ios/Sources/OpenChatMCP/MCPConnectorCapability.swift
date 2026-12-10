import Foundation
import OpenChatModels
import OpenChatCore

/// Exposes a remote MCP server's tools to the model, with an `Always / Ask / Never` policy per tool.
///
/// Tool names are namespaced as `<serverID>__<toolName>` so two servers can't collide.
/// Tools with an MCP Apps UI resource also return an inline sandboxed app card.
public struct MCPConnectorCapability: ChatCapability {
    /// Artifacts carrying MCP App HTML. Rendered by `registerMCPApps()`.
    public static let appCapabilityID = "mcp.app"
    static let maximumToolNameLength = 64

    public let serverID: String
    public let serverName: String
    public let client: MCPClient
    public let remoteTools: [MCPTool]
    /// Policies keyed by namespaced tool name. Missing tools ask.
    public var toolPolicies: [String: ApprovalPolicy]

    private static let log = OpenChatLog(category: "MCP.Connector")

    public init(serverID: String, serverName: String, client: MCPClient, tools: [MCPTool], policies: [String: ApprovalPolicy] = [:]) {
        self.serverID = serverID
        self.serverName = serverName
        self.client = client
        self.remoteTools = tools
        self.toolPolicies = policies
    }

    /// Initializes the session and discovers the server's tools.
    public static func connect(serverID: String, displayName: String, client: MCPClient, policies: [String: ApprovalPolicy] = [:]) async throws -> MCPConnectorCapability {
        let tools = try await client.listTools()
        return MCPConnectorCapability(serverID: serverID, serverName: displayName, client: client, tools: tools, policies: policies)
    }

    // MARK: ChatCapability

    public var id: String { "mcp.\(serverID)" }
    public var displayName: String { serverName }
    public var systemImage: String { "server.rack" }
    public var defaultApprovalPolicy: ApprovalPolicy { .ask }

    public var tools: [ChatToolDefinition] {
        remoteTools.map { tool in
            ChatToolDefinition(
                name: Self.namespacedName(serverID: serverID, toolName: tool.name),
                description: tool.description ?? tool.displayTitle,
                parameters: .raw(tool.inputSchema),
                isReadOnly: tool.annotations?["readOnlyHint"]?.boolValue ?? false
            )
        }
    }

    public func policy(forTool toolName: String) -> ApprovalPolicy {
        toolPolicies[toolName] ?? defaultApprovalPolicy
    }

    public mutating func setPolicy(_ policy: ApprovalPolicy, forTool toolName: String) {
        toolPolicies[toolName] = policy
    }

    /// For the Connectors sheet. `toolPolicies` feed `ChatPreferences.applyPolicies`.
    public var connectorDescriptor: ConnectorDescriptor {
        ConnectorDescriptor(
            id: id,
            displayName: serverName,
            summary: "Tools from \(serverName)",
            systemImage: systemImage,
            kind: .remoteMCP,
            isEnabled: true,
            serverURL: client.serverURL,
            toolPolicies: remoteTools.map { tool in
                let name = Self.namespacedName(serverID: serverID, toolName: tool.name)
                return ConnectorToolPolicy(toolName: name, displayName: tool.displayTitle, policy: policy(forTool: name))
            }
        )
    }

    public func toolTitle(toolName: String) -> String? {
        remoteTool(named: toolName)?.displayTitle
    }

    public func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        guard let tool = remoteTool(named: toolName) else { return nil }
        return "Use \"\(tool.displayTitle)\" on \(serverName)"
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let tool = remoteTool(named: toolName) else {
            return .failure("This tool isn't available from \(serverName) anymore.")
        }
        guard policy(forTool: toolName) != .never else {
            return .failure("This tool is turned off for \(serverName).")
        }
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = trimmed.isEmpty ? JSONValue.object([:]) : (JSONValue.parse(trimmed) ?? .object([:]))
        let result: MCPToolResult
        do {
            result = try await client.callTool(name: tool.name, arguments: arguments)
        } catch {
            Self.log.error("MCP tool \(tool.name) on \(serverID) failed: \(ChatError.wrap(error).diagnosticMessage)")
            return .failure("\(serverName) couldn't complete this request. Try again later.")
        }
        var artifacts: [ArtifactItem] = []
        if !result.isError, let uri = tool.uiResourceURI {
            do {
                let contents = try await client.readResource(uri: uri)
                if let html = contents.first(where: { $0.isHTML || $0.mimeType == nil })?.textValue {
                    artifacts.append(makeAppArtifact(title: tool.displayTitle, html: html))
                }
            } catch {
                Self.log.error("MCP app resource for \(tool.name) failed to load: \(ChatError.wrap(error).diagnosticMessage)")
            }
        }
        let output = result.textOutput
        return CapabilityResult(output: output.isEmpty ? (result.isError ? "The tool reported an error." : "Done.") : output, artifacts: artifacts, isError: result.isError)
    }

    // MARK: Helpers

    func remoteTool(named namespacedName: String) -> MCPTool? {
        remoteTools.first { Self.namespacedName(serverID: serverID, toolName: $0.name) == namespacedName }
    }

    func makeAppArtifact(title: String, html: String) -> ArtifactItem {
        let payload = MCPAppPayload(title: title, html: html, serverID: serverID, serverName: serverName)
        return ArtifactItem(
            kind: .inlineWidget,
            title: title,
            mimeType: "text/html",
            storage: .inline(html),
            capabilityID: Self.appCapabilityID,
            payload: PayloadCoding.encode(payload)
        )
    }

    /// `<serverID>__<toolName>` with anything outside `[a-zA-Z0-9_-]` replaced by `_`, at most 64 characters.
    public static func namespacedName(serverID: String, toolName: String) -> String {
        String((sanitize(serverID) + "__" + sanitize(toolName)).prefix(maximumToolNameLength))
    }

    static func sanitize(_ text: String) -> String {
        String(text.map { character -> Character in
            let isAllowed = character.isASCII && (character.isLetter || character.isNumber || character == "_" || character == "-")
            return isAllowed ? character : "_"
        })
    }
}
