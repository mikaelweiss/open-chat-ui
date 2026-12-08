import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

enum TransportTestSupport {
    static func collect(_ stream: AsyncThrowingStream<ChatStreamEvent, any Error>) async throws -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }
        return events
    }

    /// Splits data into fixed-size chunks to simulate arbitrary network boundaries.
    static func chunks(_ data: Data, size: Int) -> [Data] {
        guard size > 0 else { return [data] }
        var result: [Data] = []
        var index = data.startIndex
        while index < data.endIndex {
            let end = data.index(index, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            result.append(data.subdata(in: index..<end))
            index = end
        }
        return result
    }

    /// SSE body with one `data:` event per JSON payload.
    static func sse(_ payloads: [String], eventNames: Bool = false, done: Bool = false) -> String {
        var body = ""
        for payload in payloads {
            if eventNames, let type = JSONValue.parse(payload)?["type"]?.stringValue {
                body += "event: \(type)\n"
            }
            body += "data: \(payload)\n\n"
        }
        if done { body += "data: [DONE]\n\n" }
        return body
    }

    static func text(of events: [ChatStreamEvent]) -> String {
        events.compactMap { if case .textDelta(_, let delta) = $0 { return delta } else { return nil } }.joined()
    }

    static func reasoningText(of events: [ChatStreamEvent]) -> String {
        events.compactMap { event -> String? in
            switch event {
            case .reasoningTextDelta(_, let delta), .reasoningSummaryDelta(_, let delta): return delta
            default: return nil
            }
        }.joined()
    }

    static func completedCalls(in events: [ChatStreamEvent]) -> [ToolCallItem] {
        events.compactMap { if case .toolCallCompleted(let call) = $0 { return call } else { return nil } }
    }

    static func finishReason(in events: [ChatStreamEvent]) -> FinishReason? {
        events.compactMap { if case .completed(_, let reason) = $0 { return reason } else { return nil } }.last
    }

    static let baseURL = URL(string: "https://api.example.com/v1")!
}
