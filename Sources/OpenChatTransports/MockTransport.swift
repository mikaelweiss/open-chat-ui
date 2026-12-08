import Foundation
import OpenChatModels

/// Deterministic transport for tests, previews, and the Harness app. Needs no network or API key.
///
/// Each call to `send(_:)` consumes the next scripted step. When the script runs out, the
/// transport replies with `fallbackText`.
public final class MockTransport: ChatTransport, @unchecked Sendable {
    public enum Step: Sendable {
        /// Emits the events, then finishes.
        case events([ChatStreamEvent])
        /// Emits the events, then fails with the error.
        case eventsThenFailure([ChatStreamEvent], ChatError)
        /// Emits the events, then waits until the consumer cancels. Used to test Stop.
        case stall([ChatStreamEvent])
    }

    private let lock = NSLock()
    private var steps: [Step]
    private var recorded: [ChatRequest] = []
    private let eventDelay: Duration
    public let fallbackText: String

    public init(steps: [Step] = [], eventDelay: Duration = .zero, fallbackText: String = "This is a sample response.") {
        self.steps = steps
        self.eventDelay = eventDelay
        self.fallbackText = fallbackText
    }

    /// Requests received so far, in order.
    public var requests: [ChatRequest] {
        lock.withLock { recorded }
    }

    public var remainingSteps: Int {
        lock.withLock { steps.count }
    }

    public func enqueue(_ step: Step) {
        lock.withLock { steps.append(step) }
    }

    public func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let step: Step = lock.withLock {
            recorded.append(request)
            return steps.isEmpty ? .events(Self.textReply(fallbackText)) : steps.removeFirst()
        }
        let delay = eventDelay
        return .chatEvents { continuation in
            func emit(_ events: [ChatStreamEvent]) async throws {
                for event in events {
                    try Task.checkCancellation()
                    if delay > .zero { try await Task.sleep(for: delay) }
                    continuation.yield(event)
                }
            }
            switch step {
            case .events(let events):
                try await emit(events)
            case .eventsThenFailure(let events, let error):
                try await emit(events)
                throw error
            case .stall(let events):
                try await emit(events)
                while true {
                    try await Task.sleep(for: .seconds(3_600))
                }
            }
        }
    }

    // MARK: - Script builders

    /// A complete text reply streamed word by word.
    public static func textReply(_ text: String, itemID: String = "msg_\(UUID().uuidString.prefix(8))", responseID: String? = nil) -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = [.responseStarted(responseID: responseID, model: "mock")]
        events += chunked(text).map { .textDelta(itemID: itemID, delta: $0) }
        events.append(.completed(responseID: responseID, finishReason: .stop))
        return events
    }

    /// A reply that first reasons, then answers.
    public static func reasoningReply(summary: String, text: String, encryptedContent: String? = nil) -> [ChatStreamEvent] {
        let reasoningID = "rs_\(UUID().uuidString.prefix(8))"
        let messageID = "msg_\(UUID().uuidString.prefix(8))"
        var events: [ChatStreamEvent] = [.responseStarted(responseID: nil, model: "mock")]
        events += chunked(summary).map { .reasoningSummaryDelta(itemID: reasoningID, delta: $0) }
        events.append(.reasoningCompleted(ReasoningItem(id: reasoningID, summary: [summary], encryptedContent: encryptedContent)))
        events += chunked(text).map { .textDelta(itemID: messageID, delta: $0) }
        events.append(.completed(responseID: nil, finishReason: .stop))
        return events
    }

    /// A turn that ends with one or more client tool calls.
    public static func toolCallReply(_ calls: [(name: String, arguments: String)], preamble: String? = nil) -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = [.responseStarted(responseID: nil, model: "mock")]
        if let preamble {
            let messageID = "msg_\(UUID().uuidString.prefix(8))"
            events += chunked(preamble).map { .textDelta(itemID: messageID, delta: $0) }
        }
        for call in calls {
            let itemID = "fc_\(UUID().uuidString.prefix(8))"
            let callID = "call_\(UUID().uuidString.prefix(8))"
            events.append(.toolCallStarted(itemID: itemID, callID: callID, name: call.name))
            events.append(.toolCallArgumentsDelta(itemID: itemID, delta: call.arguments))
            events.append(.toolCallCompleted(ToolCallItem(id: itemID, callID: callID, name: call.name, argumentsJSON: call.arguments)))
        }
        events.append(.completed(responseID: nil, finishReason: .toolCalls))
        return events
    }

    /// Splits text into word-sized deltas, keeping whitespace attached so joining restores the input.
    public static func chunked(_ text: String) -> [String] {
        var chunks: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == " " || character == "\n" {
                chunks.append(current)
                current = ""
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
