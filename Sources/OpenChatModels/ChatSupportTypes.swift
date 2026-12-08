import Foundation

public struct ChatAttachment: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case image
        case file
        case audio
    }

    public var id: UUID
    public var kind: Kind
    public var filename: String
    public var mimeType: String
    /// Inline bytes. Either `data` or `url` is set.
    public var data: Data?
    public var url: URL?

    public init(id: UUID = UUID(), kind: Kind, filename: String, mimeType: String, data: Data? = nil, url: URL? = nil) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.mimeType = mimeType
        self.data = data
        self.url = url
    }

    public var byteCount: Int? {
        data?.count
    }

    /// `data:` URL for inline transmission to providers.
    public var dataURL: String? {
        guard let data else { return nil }
        return "data:\(mimeType);base64,\(data.base64EncodedString())"
    }
}

public struct TokenUsage: Sendable, Hashable, Codable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int
    public var cachedInputTokens: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0, reasoningTokens: Int = 0, cachedInputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.cachedInputTokens = cachedInputTokens
    }

    public var totalTokens: Int {
        inputTokens + outputTokens
    }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            inputTokens: lhs.inputTokens + rhs.inputTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            reasoningTokens: lhs.reasoningTokens + rhs.reasoningTokens,
            cachedInputTokens: lhs.cachedInputTokens + rhs.cachedInputTokens
        )
    }
}

public enum FinishReason: String, Sendable, Hashable, Codable {
    case stop
    case length
    case toolCalls = "tool_calls"
    case contentFilter = "content_filter"
    case cancelled
    case error
    case unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FinishReason(rawValue: raw) ?? .unknown
    }

    /// Maps the many provider spellings onto the canonical cases.
    public init(providerValue: String?) {
        switch providerValue?.lowercased() {
        case "stop", "end_turn", "stop_sequence", "completed", "finish_reason_stop", "eos": self = .stop
        case "length", "max_tokens", "max_output_tokens", "incomplete": self = .length
        case "tool_calls", "tool_use", "function_call": self = .toolCalls
        case "content_filter", "safety", "refusal", "recitation": self = .contentFilter
        case "cancelled", "canceled": self = .cancelled
        case "error", "failed": self = .error
        case nil: self = .stop
        default: self = .unknown
        }
    }
}

public enum ReasoningEffort: String, Sendable, Hashable, Codable, CaseIterable {
    case none
    case low
    case medium
    case high

    public var displayName: String {
        switch self {
        case .none: return "Off"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

public struct ModelDescriptor: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var displayName: String
    public var summary: String?
    public var supportsReasoning: Bool
    public var supportsTools: Bool
    public var supportsImages: Bool
    public var supportsFiles: Bool
    public var contextWindow: Int?
    public var defaultReasoningEffort: ReasoningEffort?

    public init(
        id: String,
        displayName: String,
        summary: String? = nil,
        supportsReasoning: Bool = false,
        supportsTools: Bool = true,
        supportsImages: Bool = false,
        supportsFiles: Bool = false,
        contextWindow: Int? = nil,
        defaultReasoningEffort: ReasoningEffort? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.supportsReasoning = supportsReasoning
        self.supportsTools = supportsTools
        self.supportsImages = supportsImages
        self.supportsFiles = supportsFiles
        self.contextWindow = contextWindow
        self.defaultReasoningEffort = defaultReasoningEffort
    }
}

public struct ChatSkill: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    /// Instructions appended to the system prompt while the skill is enabled.
    public var instructions: String
    public var isEnabled: Bool

    public init(id: String, name: String, summary: String, instructions: String, isEnabled: Bool = false) {
        self.id = id
        self.name = name
        self.summary = summary
        self.instructions = instructions
        self.isEnabled = isEnabled
    }
}

public struct ConnectorToolPolicy: Sendable, Hashable, Codable, Identifiable {
    public var toolName: String
    public var displayName: String
    public var policy: ApprovalPolicy

    public var id: String { toolName }

    public init(toolName: String, displayName: String, policy: ApprovalPolicy) {
        self.toolName = toolName
        self.displayName = displayName
        self.policy = policy
    }
}

public struct ConnectorDescriptor: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case builtIn
        case appleFramework
        case remoteMCP
    }

    public var id: String
    public var displayName: String
    public var summary: String
    public var systemImage: String
    public var kind: Kind
    public var isEnabled: Bool
    public var serverURL: URL?
    public var toolPolicies: [ConnectorToolPolicy]

    public init(
        id: String,
        displayName: String,
        summary: String,
        systemImage: String,
        kind: Kind,
        isEnabled: Bool = false,
        serverURL: URL? = nil,
        toolPolicies: [ConnectorToolPolicy] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.systemImage = systemImage
        self.kind = kind
        self.isEnabled = isEnabled
        self.serverURL = serverURL
        self.toolPolicies = toolPolicies
    }

    public func policy(forTool toolName: String) -> ApprovalPolicy? {
        toolPolicies.first { $0.toolName == toolName }?.policy
    }
}
