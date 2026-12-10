import Foundation
import OpenChatModels

/// Information a capability receives when one of its tools runs.
public struct CapabilityContext: Sendable, Hashable {
    public var conversationID: UUID
    public var isIncognito: Bool
    public var locale: Locale
    public var timeZone: TimeZone
    public var now: Date

    public init(conversationID: UUID, isIncognito: Bool = false, locale: Locale = .current, timeZone: TimeZone = .current, now: Date = Date()) {
        self.conversationID = conversationID
        self.isIncognito = isIncognito
        self.locale = locale
        self.timeZone = timeZone
        self.now = now
    }
}

/// What a tool produced: text for the model plus optional artifacts for the UI.
public struct CapabilityResult: Sendable, Hashable {
    /// Output sent back to the model, usually JSON text.
    public var output: String
    public var artifacts: [ArtifactItem]
    public var isError: Bool

    public init(output: String, artifacts: [ArtifactItem] = [], isError: Bool = false) {
        self.output = output
        self.artifacts = artifacts
        self.isError = isError
    }
}

/// An opt-in capability: tools the model may call and the logic that runs them.
///
/// Capabilities are pure Swift. Their UI renderers register separately in `OpenChatUI`'s
/// `CapabilityViewRegistry`, keyed by the same `id`, so this layer never imports SwiftUI.
public protocol ChatCapability: Sendable {
    var id: String { get }
    var displayName: String { get }
    var systemImage: String { get }
    /// Tools injected into requests only while the capability is enabled.
    var tools: [ChatToolDefinition] { get }
    var defaultApprovalPolicy: ApprovalPolicy { get }
    /// Plain-language description of what a call will do, shown on the approval card.
    func approvalSummary(toolName: String, argumentsJSON: String) -> String?
    /// The tool's readable name, such as "Read Scripture Passage". `nil` falls back to the tool name.
    func toolTitle(toolName: String) -> String?
    func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult
}

extension ChatCapability {
    public func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        nil
    }

    public func toolTitle(toolName: String) -> String? {
        nil
    }
}

/// The set of registered capabilities, which ones are on, and per-tool approval overrides.
public struct CapabilityRegistry: Sendable {
    private var capabilities: [any ChatCapability] = []
    private var enabledIDs: Set<String> = []
    private var policyOverrides: [String: ApprovalPolicy] = [:]

    public init(_ capabilities: [any ChatCapability] = [], enabled: Bool = true) {
        for capability in capabilities {
            register(capability, enabled: enabled)
        }
    }

    /// Adds or replaces a capability with the same `id`.
    public mutating func register(_ capability: any ChatCapability, enabled: Bool = true) {
        capabilities.removeAll { $0.id == capability.id }
        capabilities.append(capability)
        if enabled {
            enabledIDs.insert(capability.id)
        } else {
            enabledIDs.remove(capability.id)
        }
    }

    public mutating func setEnabled(_ id: String, _ enabled: Bool) {
        guard capabilities.contains(where: { $0.id == id }) else { return }
        if enabled {
            enabledIDs.insert(id)
        } else {
            enabledIDs.remove(id)
        }
    }

    public func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    public var all: [any ChatCapability] {
        capabilities
    }

    public var enabled: [any ChatCapability] {
        capabilities.filter { enabledIDs.contains($0.id) }
    }

    /// Tools sent to the model. Tools of disabled capabilities are never included.
    public var enabledTools: [ChatToolDefinition] {
        var seen: Set<String> = []
        var tools: [ChatToolDefinition] = []
        for capability in enabled {
            for tool in capability.tools where seen.insert(tool.name).inserted {
                tools.append(tool)
            }
        }
        return tools
    }

    /// The enabled capability that owns `toolName`, if any.
    public func capability(forTool toolName: String) -> (any ChatCapability)? {
        enabled.first { capability in capability.tools.contains { $0.name == toolName } }
    }

    public mutating func setPolicy(_ policy: ApprovalPolicy?, forTool toolName: String) {
        policyOverrides[toolName] = policy
    }

    /// Per-tool override first, then the owning capability's default. Unknown tools ask.
    public func policy(forTool toolName: String) -> ApprovalPolicy {
        if let override = policyOverrides[toolName] { return override }
        return capability(forTool: toolName)?.defaultApprovalPolicy ?? .ask
    }
}
