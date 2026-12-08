import Foundation
import OpenChatModels

public enum HistoryMode: String, Sendable, Hashable, Codable {
    /// The client sends the full item history every turn. Switching providers never breaks.
    case stateless
    /// The client sends only new items plus `previous_response_id`. Open Responses only.
    case statefulPreviousResponseID
}

public enum WireFormat: String, Sendable, Hashable, Codable {
    case openResponses
    case chatCompletions
    /// Tries Open Responses first and falls back to Chat Completions only on HTTP 404 or 405.
    case auto
}

public enum ToolChoice: Sendable, Hashable {
    case auto
    case none
    case required
    case function(name: String)
}

public struct ChatRequest: Sendable, Hashable {
    public var model: String
    /// Conversation history in order. In stateful mode, only the items after `previousResponseID`.
    public var items: [ChatItem]
    /// System-level instructions (system prompt, project instructions, enabled skills).
    public var instructions: String?
    public var tools: [ChatToolDefinition]
    public var toolChoice: ToolChoice
    public var reasoningEffort: ReasoningEffort?
    public var historyMode: HistoryMode
    public var previousResponseID: String?
    public var temperature: Double?
    public var maxOutputTokens: Int?
    /// Whether the provider may store the response. Defaults to `false` for stateless privacy.
    public var store: Bool
    public var metadata: [String: String]

    public init(
        model: String,
        items: [ChatItem],
        instructions: String? = nil,
        tools: [ChatToolDefinition] = [],
        toolChoice: ToolChoice = .auto,
        reasoningEffort: ReasoningEffort? = nil,
        historyMode: HistoryMode = .stateless,
        previousResponseID: String? = nil,
        temperature: Double? = nil,
        maxOutputTokens: Int? = nil,
        store: Bool = false,
        metadata: [String: String] = [:]
    ) {
        self.model = model
        self.items = items
        self.instructions = instructions
        self.tools = tools
        self.toolChoice = toolChoice
        self.reasoningEffort = reasoningEffort
        self.historyMode = historyMode
        self.previousResponseID = previousResponseID
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.store = store
        self.metadata = metadata
    }
}

/// Streams one model response. Cancelling the consuming task cancels the network request.
///
/// Streams finish by throwing a `ChatError` on failure; they never surface raw transport errors.
public protocol ChatTransport: Sendable {
    func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error>
}

extension AsyncThrowingStream where Element == ChatStreamEvent, Failure == any Error {
    /// Runs `body` in a task wired to the stream's lifetime, mapping every error to `ChatError`.
    public static func chatEvents(
        _ body: @escaping @Sendable (Continuation) async throws -> Void
    ) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ChatError.wrap(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
