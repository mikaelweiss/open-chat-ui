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
    /// Runs the response as a server-side background run that keeps going if the app disconnects.
    /// Requires the provider to store the response, so transports that support it also send `store: true`.
    public var background: Bool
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
        background: Bool = false,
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
        self.background = background
        self.metadata = metadata
    }
}

/// Streams one model response. Cancelling the consuming task cancels the network request.
///
/// Streams finish by throwing a `ChatError` on failure; they never surface raw transport errors.
public protocol ChatTransport: Sendable {
    func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error>
}

/// A transport whose responses can run in the background on the server and be re-attached later,
/// for example after the app was suspended or relaunched.
///
/// `runID` is the provider's response ID, delivered as `ChatStreamEvent.responseStarted`.
public protocol ResumableChatTransport: ChatTransport {
    /// Streams the run's events again. With `afterSequence`, only events after that sequence number arrive.
    func resume(runID: String, afterSequence: Int?) -> AsyncThrowingStream<ChatStreamEvent, any Error>
    /// Asks the server to stop the run.
    func cancel(runID: String) async throws
    /// Forwards a decision about a tool call that waits for approval on the server.
    func resolveApproval(runID: String, callID: String, decision: ApprovalDecision) async throws
}

extension ResumableChatTransport {
    public func resolveApproval(runID: String, callID: String, decision: ApprovalDecision) async throws {
        throw ChatError(.unsupportedEndpoint, diagnostic: "This transport can't forward approvals for server-side tool calls")
    }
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
