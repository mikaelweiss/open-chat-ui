import Foundation

public enum MessageRole: String, Sendable, Hashable, Codable, CaseIterable {
    case system
    case developer
    case user
    case assistant
}

public enum ItemStatus: String, Sendable, Hashable, Codable {
    case inProgress = "in_progress"
    case completed
    case incomplete
    case failed
    case cancelled
}

public enum MessageFeedback: String, Sendable, Hashable, Codable {
    case positive
    case negative
}

public struct Citation: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var url: URL?
    public var snippet: String?
    /// UTF-16 offsets into the message text the citation supports, when the provider reports them.
    public var startIndex: Int?
    public var endIndex: Int?

    public init(id: String = UUID().uuidString, title: String, url: URL? = nil, snippet: String? = nil, startIndex: Int? = nil, endIndex: Int? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.snippet = snippet
        self.startIndex = startIndex
        self.endIndex = endIndex
    }

    public var domain: String? {
        guard let host = url?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

public enum MessagePart: Sendable, Hashable, Codable {
    case text(String)
    case image(ChatAttachment)
    case file(ChatAttachment)
    case audio(ChatAttachment)
    case citation(Citation)

    public var text: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    public var attachment: ChatAttachment? {
        switch self {
        case .image(let value), .file(let value), .audio(let value): return value
        case .text, .citation: return nil
        }
    }
}

public struct MessageItem: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var role: MessageRole
    public var parts: [MessagePart]
    public var status: ItemStatus
    public var createdAt: Date
    public var feedback: MessageFeedback?
    public var usage: TokenUsage?
    public var finishReason: FinishReason?
    public var modelID: String?

    public init(
        id: String = UUID().uuidString,
        role: MessageRole,
        parts: [MessagePart],
        status: ItemStatus = .completed,
        createdAt: Date = Date(),
        feedback: MessageFeedback? = nil,
        usage: TokenUsage? = nil,
        finishReason: FinishReason? = nil,
        modelID: String? = nil
    ) {
        self.id = id
        self.role = role
        self.parts = parts
        self.status = status
        self.createdAt = createdAt
        self.feedback = feedback
        self.usage = usage
        self.finishReason = finishReason
        self.modelID = modelID
    }

    public init(id: String = UUID().uuidString, role: MessageRole, text: String, status: ItemStatus = .completed, createdAt: Date = Date()) {
        self.init(id: id, role: role, parts: [.text(text)], status: status, createdAt: createdAt)
    }

    /// All text parts joined in order.
    public var text: String {
        parts.compactMap(\.text).joined()
    }

    public var citations: [Citation] {
        parts.compactMap { if case .citation(let value) = $0 { return value } else { return nil } }
    }

    public var attachments: [ChatAttachment] {
        parts.compactMap(\.attachment)
    }

    /// Appends streamed text, merging into the trailing text part when there is one.
    public mutating func appendText(_ delta: String) {
        if case .text(let existing)? = parts.last {
            parts[parts.count - 1] = .text(existing + delta)
        } else {
            parts.append(.text(delta))
        }
    }
}

public struct ReasoningItem: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    /// Human-readable reasoning summary paragraphs.
    public var summary: [String]
    /// Raw reasoning text, when the provider exposes it.
    public var content: String
    /// Opaque provider blob that must be sent back verbatim in stateless mode.
    public var encryptedContent: String?
    /// The reasoning item exactly as an Open Responses server returned it, sent back unchanged so
    /// fields the standard doesn't name, such as a signature, survive the round trip.
    public var providerItem: JSONValue?
    public var status: ItemStatus
    public var startedAt: Date
    public var completedAt: Date?

    public init(
        id: String = UUID().uuidString,
        summary: [String] = [],
        content: String = "",
        encryptedContent: String? = nil,
        providerItem: JSONValue? = nil,
        status: ItemStatus = .completed,
        startedAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.summary = summary
        self.content = content
        self.encryptedContent = encryptedContent
        self.providerItem = providerItem
        self.status = status
        self.startedAt = startedAt
        self.completedAt = completedAt
    }

    public var summaryText: String {
        summary.joined(separator: "\n\n")
    }

    /// Text the UI may show: the summary if present, otherwise the raw content.
    public var displayText: String {
        let summary = summaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        return summary.isEmpty ? content.trimmingCharacters(in: .whitespacesAndNewlines) : summary
    }

    /// Reasoning with nothing to show must never render as an empty disclosure row.
    public var hasVisibleContent: Bool {
        !displayText.isEmpty
    }

    public var duration: TimeInterval? {
        completedAt.map { $0.timeIntervalSince(startedAt) }
    }
}

public enum ToolOrigin: Sendable, Hashable, Codable {
    case client
    case server
    case mcp(serverID: String)

    /// Hosted tools and remote MCP calls run by the provider. Their calls and outputs stay on the
    /// server and are never replayed to a model as client function calls.
    public var isServerSide: Bool {
        self != .client
    }
}

public enum ToolApprovalState: String, Sendable, Hashable, Codable {
    case notRequired
    case pending
    case allowedOnce
    case allowedAlways
    case declined
    /// The policy for this tool is `.never`, so the call was refused without asking.
    case blocked

    public var permitsExecution: Bool {
        switch self {
        case .notRequired, .allowedOnce, .allowedAlways: return true
        case .pending, .declined, .blocked: return false
        }
    }
}

public enum ApprovalPolicy: String, Sendable, Hashable, Codable, CaseIterable {
    case alwaysAllow
    case ask
    case never
}

public enum ApprovalDecision: String, Sendable, Hashable, Codable {
    case allowOnce
    case allowAlways
    case decline
}

public struct ToolCallItem: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    /// Identifier that links the call to its result on the wire.
    public var callID: String
    public var name: String
    public var argumentsJSON: String
    public var origin: ToolOrigin
    public var status: ItemStatus
    public var approval: ToolApprovalState
    public var capabilityID: String?
    /// Plain-language description of what the call will do, shown on approval cards.
    public var approvalSummary: String?
    /// The tool's readable name from its capability, such as "Read Scripture Passage".
    public var displayTitle: String?

    public init(
        id: String = UUID().uuidString,
        callID: String,
        name: String,
        argumentsJSON: String,
        origin: ToolOrigin = .client,
        status: ItemStatus = .completed,
        approval: ToolApprovalState = .notRequired,
        capabilityID: String? = nil,
        approvalSummary: String? = nil,
        displayTitle: String? = nil
    ) {
        self.id = id
        self.callID = callID
        self.name = name
        self.argumentsJSON = argumentsJSON
        self.origin = origin
        self.status = status
        self.approval = approval
        self.capabilityID = capabilityID
        self.approvalSummary = approvalSummary
        self.displayTitle = displayTitle
    }

    public var arguments: JSONValue? {
        JSONValue.parse(argumentsJSON)
    }
}

public struct ToolResultItem: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var callID: String
    public var name: String
    /// Output sent back to the model, usually JSON text.
    public var output: String
    public var isError: Bool
    public var artifactIDs: [String]
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        callID: String,
        name: String,
        output: String,
        isError: Bool = false,
        artifactIDs: [String] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.callID = callID
        self.name = name
        self.output = output
        self.isError = isError
        self.artifactIDs = artifactIDs
        self.createdAt = createdAt
    }
}

public enum ArtifactKind: String, Sendable, Hashable, Codable {
    case inlineWidget
    case artifact
    case file
}

public enum ArtifactStorage: Sendable, Hashable, Codable {
    case inline(String)
    case data(Data)
    case url(URL)
}

public struct ArtifactItem: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var kind: ArtifactKind
    public var title: String
    public var mimeType: String
    public var filename: String?
    public var storage: ArtifactStorage
    /// Capability that renders this artifact, for example `cards.weather`.
    public var capabilityID: String?
    /// Structured payload for capability renderers.
    public var payload: JSONValue?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: ArtifactKind,
        title: String,
        mimeType: String,
        filename: String? = nil,
        storage: ArtifactStorage,
        capabilityID: String? = nil,
        payload: JSONValue? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.mimeType = mimeType
        self.filename = filename
        self.storage = storage
        self.capabilityID = capabilityID
        self.payload = payload
        self.createdAt = createdAt
    }
}

extension Array where Element == ChatItem {
    /// Call IDs of server-side tool calls, so transports can leave out their results too.
    public var serverToolCallIDs: Set<String> {
        Set(compactMap { item -> String? in
            guard let call = item.toolCall, call.origin.isServerSide else { return nil }
            return call.callID
        })
    }
}

public enum ChatItem: Sendable, Hashable, Codable, Identifiable {
    case message(MessageItem)
    case reasoning(ReasoningItem)
    case toolCall(ToolCallItem)
    case toolResult(ToolResultItem)
    case artifact(ArtifactItem)

    public var id: String {
        switch self {
        case .message(let item): return item.id
        case .reasoning(let item): return item.id
        case .toolCall(let item): return item.id
        case .toolResult(let item): return item.id
        case .artifact(let item): return item.id
        }
    }

    public var message: MessageItem? {
        if case .message(let item) = self { return item }
        return nil
    }

    public var reasoning: ReasoningItem? {
        if case .reasoning(let item) = self { return item }
        return nil
    }

    public var toolCall: ToolCallItem? {
        if case .toolCall(let item) = self { return item }
        return nil
    }

    public var toolResult: ToolResultItem? {
        if case .toolResult(let item) = self { return item }
        return nil
    }

    public var artifact: ArtifactItem? {
        if case .artifact(let item) = self { return item }
        return nil
    }
}
