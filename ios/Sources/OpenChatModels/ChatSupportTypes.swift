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

/// How hard a model thinks before answering, lowest first. Providers accept different subsets, so
/// each `ModelDescriptor` lists the levels its model takes.
public enum ReasoningEffort: String, Sendable, Hashable, Codable, CaseIterable, CodingKeyRepresentable {
    case none
    case minimal
    case low
    case medium
    case high
    case xhigh
    case max

    public var displayName: String {
        switch self {
        case .none: return "Off"
        case .minimal: return "Minimal"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "Extra"
        case .max: return "Max"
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
    /// Listed first in the model picker. Other models sit under "More models".
    public var isFeatured: Bool
    /// A short note under the name, such as when the model is going away.
    public var notice: String?
    /// The effort levels this model accepts, lowest first.
    public var reasoningEfforts: [ReasoningEffort]
    /// Short cautions shown beside a level in the picker, such as "4× or more usage" for Max.
    public var effortWarnings: [ReasoningEffort: String]

    public init(
        id: String,
        displayName: String,
        summary: String? = nil,
        supportsReasoning: Bool = false,
        supportsTools: Bool = true,
        supportsImages: Bool = false,
        supportsFiles: Bool = false,
        contextWindow: Int? = nil,
        defaultReasoningEffort: ReasoningEffort? = nil,
        isFeatured: Bool = true,
        notice: String? = nil,
        reasoningEfforts: [ReasoningEffort] = [.low, .medium, .high],
        effortWarnings: [ReasoningEffort: String] = [:]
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
        self.isFeatured = isFeatured
        self.notice = notice
        self.reasoningEfforts = reasoningEfforts
        self.effortWarnings = effortWarnings
    }

    /// The effort a new chat starts at: the model's default, else Medium, else its lowest level.
    /// `nil` for models that don't reason.
    public var startingEffort: ReasoningEffort? {
        guard supportsReasoning else { return nil }
        if let defaultReasoningEffort { return defaultReasoningEffort }
        return reasoningEfforts.contains(.medium) ? .medium : reasoningEfforts.first
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, summary, supportsReasoning, supportsTools, supportsImages, supportsFiles
        case contextWindow, defaultReasoningEffort, isFeatured, notice, reasoningEfforts, effortWarnings
    }

    /// Missing fields take their defaults, so partial model lists still decode.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            displayName: try container.decode(String.self, forKey: .displayName),
            summary: try container.decodeIfPresent(String.self, forKey: .summary),
            supportsReasoning: try container.decodeIfPresent(Bool.self, forKey: .supportsReasoning) ?? false,
            supportsTools: try container.decodeIfPresent(Bool.self, forKey: .supportsTools) ?? true,
            supportsImages: try container.decodeIfPresent(Bool.self, forKey: .supportsImages) ?? false,
            supportsFiles: try container.decodeIfPresent(Bool.self, forKey: .supportsFiles) ?? false,
            contextWindow: try container.decodeIfPresent(Int.self, forKey: .contextWindow),
            defaultReasoningEffort: try container.decodeIfPresent(ReasoningEffort.self, forKey: .defaultReasoningEffort),
            isFeatured: try container.decodeIfPresent(Bool.self, forKey: .isFeatured) ?? true,
            notice: try container.decodeIfPresent(String.self, forKey: .notice),
            reasoningEfforts: try container.decodeIfPresent([ReasoningEffort].self, forKey: .reasoningEfforts) ?? [.low, .medium, .high],
            effortWarnings: try container.decodeIfPresent([ReasoningEffort: String].self, forKey: .effortWarnings) ?? [:]
        )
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
