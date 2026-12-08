import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels

/// Chat Completions wire format: `POST /chat/completions`, the universal fallback.
public struct ChatCompletionsTransport: ChatTransport {
    public let baseURL: URL
    public let auth: any AuthProvider
    public let extraHeaders: [String: String]
    private let httpClient: any HTTPClient

    public init(endpoint: ChatEndpoint, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.init(baseURL: endpoint.baseURL, auth: endpoint.auth, extraHeaders: endpoint.extraHeaders, httpClient: httpClient)
    }

    public init(baseURL: URL, auth: any AuthProvider, extraHeaders: [String: String] = [:], httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.baseURL = baseURL
        self.auth = auth
        self.extraHeaders = extraHeaders
        self.httpClient = httpClient
    }

    public var url: URL {
        baseURL.appendingEndpointPath("chat/completions")
    }

    public func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let url = url
        let auth = auth
        let headers = extraHeaders
        let client = httpClient
        return .chatEvents { continuation in
            let urlRequest = try await WireSupport.makeStreamingRequest(url: url, body: Self.requestBody(for: request), extraHeaders: headers, auth: auth)
            let body = try await client.checkedStream(for: urlRequest)
            var parser = ChatCompletionsEventParser()
            for try await event in body.serverSentEvents() {
                for output in try parser.handle(event) {
                    continuation.yield(output)
                }
            }
            for output in parser.finish() {
                continuation.yield(output)
            }
        }
    }

    // MARK: - Request body

    public static func requestBody(for request: ChatRequest) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(request.model),
            "messages": .array(messages(for: request)),
            "stream": true,
            "stream_options": ["include_usage": true]
        ]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                [
                    "type": "function",
                    "function": [
                        "name": .string(tool.name),
                        "description": .string(tool.description),
                        "parameters": tool.parameters.jsonValue
                    ]
                ]
            })
            switch request.toolChoice {
            case .auto: body["tool_choice"] = "auto"
            case .none: body["tool_choice"] = "none"
            case .required: body["tool_choice"] = "required"
            case .function(let name): body["tool_choice"] = ["type": "function", "function": ["name": .string(name)]]
            }
        }
        if let effort = request.reasoningEffort { body["reasoning_effort"] = .string(effort.rawValue) }
        if let temperature = request.temperature { body["temperature"] = .number(temperature) }
        if let maxOutputTokens = request.maxOutputTokens { body["max_tokens"] = .number(Double(maxOutputTokens)) }
        return .object(body)
    }

    static func messages(for request: ChatRequest) -> [JSONValue] {
        var messages: [[String: JSONValue]] = []
        if let instructions = request.instructions, !instructions.isEmpty {
            messages.append(["role": "system", "content": .string(instructions)])
        }
        // Index of the assistant message that tool calls in the current turn attach to.
        var openAssistant: Int?
        let serverCallIDs = request.items.serverToolCallIDs
        for item in request.items {
            switch item {
            case .message(let message):
                switch message.role {
                case .assistant:
                    messages.append(["role": "assistant", "content": .string(message.text)])
                    openAssistant = messages.count - 1
                case .user, .system, .developer:
                    messages.append(["role": .string(message.role.rawValue), "content": userContent(for: message)])
                    openAssistant = nil
                }
            case .toolCall(let call):
                if call.origin.isServerSide { continue }
                let index: Int
                if let openAssistant {
                    index = openAssistant
                } else {
                    messages.append(["role": "assistant", "content": .null])
                    index = messages.count - 1
                    openAssistant = index
                }
                var calls = messages[index]["tool_calls"]?.arrayValue ?? []
                calls.append([
                    "id": .string(call.callID),
                    "type": "function",
                    "function": ["name": .string(call.name), "arguments": .string(call.argumentsJSON)]
                ])
                messages[index]["tool_calls"] = .array(calls)
                if messages[index]["content"]?.stringValue == "" { messages[index]["content"] = .null }
            case .toolResult(let result):
                if serverCallIDs.contains(result.callID) { continue }
                messages.append(["role": "tool", "tool_call_id": .string(result.callID), "content": .string(result.output)])
                openAssistant = nil
            case .reasoning, .artifact:
                continue
            }
        }
        // Drop assistant turns that ended up with neither text nor tool calls, such as a cancelled reply.
        return messages.filter { message in
            guard message["role"]?.stringValue == "assistant" else { return true }
            return message["tool_calls"] != nil || !(message["content"]?.stringValue ?? "").isEmpty
        }.map(JSONValue.object)
    }

    static func userContent(for message: MessageItem) -> JSONValue {
        let hasAttachments = message.parts.contains { $0.attachment != nil }
        guard hasAttachments else { return .string(message.text) }
        let parts = message.parts.compactMap { part -> JSONValue? in
            switch part {
            case .text(let text):
                return ["type": "text", "text": .string(text)]
            case .image(let attachment):
                guard let url = attachment.dataURL ?? attachment.url?.absoluteString else { return nil }
                return ["type": "image_url", "image_url": ["url": .string(url)]]
            case .file(let attachment):
                guard let dataURL = attachment.dataURL else {
                    WireSupport.log.info("Skipping file attachment without inline data for Chat Completions")
                    return nil
                }
                return ["type": "file", "file": ["filename": .string(attachment.filename), "file_data": .string(dataURL)]]
            case .audio(let attachment):
                guard let data = attachment.data else { return nil }
                let format = attachment.mimeType.contains("mpeg") || attachment.mimeType.contains("mp3") ? "mp3" : "wav"
                return ["type": "input_audio", "input_audio": ["data": .string(data.base64EncodedString()), "format": .string(format)]]
            case .citation:
                return nil
            }
        }
        return .array(parts)
    }
}

/// Splits inline `<think>...</think>` reasoning out of streamed content, even when a tag is split across chunks.
public struct ThinkTagSplitter: Sendable, Hashable {
    public enum Segment: Sendable, Hashable {
        case text(String)
        case reasoning(String)
    }

    static let openTag = "<think>"
    static let closeTag = "</think>"

    public private(set) var isInsideThink = false
    private var pending = ""
    private var trimLeadingText = false

    public init() {}

    public mutating func feed(_ chunk: String) -> [Segment] {
        var buffer = pending + chunk
        pending = ""
        var segments: [Segment] = []
        while !buffer.isEmpty {
            let tag = isInsideThink ? Self.closeTag : Self.openTag
            if let range = buffer.range(of: tag) {
                emit(String(buffer[..<range.lowerBound]), into: &segments)
                isInsideThink.toggle()
                if !isInsideThink { trimLeadingText = true }
                buffer = String(buffer[range.upperBound...])
            } else {
                let held = Self.partialTagSuffixLength(of: buffer, tag: tag)
                emit(String(buffer.dropLast(held)), into: &segments)
                pending = String(buffer.suffix(held))
                buffer = ""
            }
        }
        return segments
    }

    /// Flushes any held-back partial tag as ordinary content.
    public mutating func finish() -> [Segment] {
        var segments: [Segment] = []
        emit(pending, into: &segments)
        pending = ""
        return segments
    }

    private mutating func emit(_ text: String, into segments: inout [Segment]) {
        guard !text.isEmpty else { return }
        if isInsideThink {
            append(.reasoning(text), to: &segments)
        } else {
            var text = text
            if trimLeadingText {
                text = String(text.drop(while: { $0.isWhitespace || $0.isNewline }))
                guard !text.isEmpty else { return }
                trimLeadingText = false
            }
            append(.text(text), to: &segments)
        }
    }

    private func append(_ segment: Segment, to segments: inout [Segment]) {
        switch (segments.last, segment) {
        case (.text(let existing)?, .text(let new)):
            segments[segments.count - 1] = .text(existing + new)
        case (.reasoning(let existing)?, .reasoning(let new)):
            segments[segments.count - 1] = .reasoning(existing + new)
        default:
            segments.append(segment)
        }
    }

    static func partialTagSuffixLength(of buffer: String, tag: String) -> Int {
        let limit = min(tag.count - 1, buffer.count)
        guard limit > 0 else { return 0 }
        for length in stride(from: limit, through: 1, by: -1) where buffer.hasSuffix(tag.prefix(length)) {
            return length
        }
        return 0
    }
}

/// Turns Chat Completions SSE chunks into canonical `ChatStreamEvent`s.
public struct ChatCompletionsEventParser: Sendable {
    private struct PendingToolCall: Sendable {
        var itemID: String
        var callID: String
        var name: String
        var arguments: String
        var started: Bool
        var completed: Bool
    }

    public let messageID: String
    public let reasoningID: String
    public private(set) var responseID: String?

    private var started = false
    private var finished = false
    private var splitter = ThinkTagSplitter()
    private var reasoningText = ""
    private var reasoningStartedAt: Date?
    private var toolCalls: [Int: PendingToolCall] = [:]
    private var finishReason: FinishReason?

    public init(messageID: String = "msg_\(UUID().uuidString)", reasoningID: String = "rs_\(UUID().uuidString)") {
        self.messageID = messageID
        self.reasoningID = reasoningID
    }

    public mutating func handle(_ event: SSEEvent) throws -> [ChatStreamEvent] {
        guard !finished, !event.isDone else { return [] }
        guard let json = JSONValue.parse(event.data) else {
            WireSupport.log.error("Ignoring malformed Chat Completions chunk: \(event.data.prefix(200))")
            return []
        }
        if json["error"] != nil {
            finished = true
            throw ProviderErrorMapping.error(from: json)
        }
        var events: [ChatStreamEvent] = []
        if !started {
            started = true
            responseID = json["id"]?.stringValue
            events.append(.responseStarted(responseID: responseID, model: json["model"]?.stringValue))
        }
        if let choice = json["choices"]?[0] {
            let delta = choice["delta"] ?? choice["message"]
            if let reasoning = delta?["reasoning_content"]?.stringValue ?? delta?["reasoning"]?.stringValue, !reasoning.isEmpty {
                events.append(appendReasoning(reasoning))
            }
            if let content = delta?["content"]?.stringValue, !content.isEmpty {
                for segment in splitter.feed(content) {
                    events.append(streamEvent(for: segment))
                }
            }
            if let calls = delta?["tool_calls"]?.arrayValue {
                for (position, call) in calls.enumerated() {
                    events += handleToolCallDelta(call, fallbackIndex: position)
                }
            }
            if let reason = choice["finish_reason"]?.stringValue {
                finishReason = FinishReason(providerValue: reason)
                events += completeToolCalls()
            }
        }
        if let usage = json["usage"], usage.objectValue != nil {
            events.append(.usage(WireSupport.usage(
                input: usage["prompt_tokens"],
                output: usage["completion_tokens"],
                cached: usage["prompt_tokens_details"]?["cached_tokens"],
                reasoning: usage["completion_tokens_details"]?["reasoning_tokens"]
            )))
        }
        return events
    }

    /// Call when the byte stream ends: flushes held text, completes reasoning and tool calls, then `completed`.
    public mutating func finish() -> [ChatStreamEvent] {
        guard !finished else { return [] }
        finished = true
        var events = splitter.finish().map { streamEvent(for: $0) }
        if !reasoningText.isEmpty {
            events.append(.reasoningCompleted(ReasoningItem(
                id: reasoningID,
                content: reasoningText,
                status: .completed,
                startedAt: reasoningStartedAt ?? Date(),
                completedAt: Date()
            )))
        }
        events += completeToolCalls()
        var reason = finishReason ?? .stop
        if !toolCalls.isEmpty, reason == .stop || reason == .unknown {
            reason = .toolCalls
        }
        events.append(.completed(responseID: responseID, finishReason: reason))
        return events
    }

    private mutating func streamEvent(for segment: ThinkTagSplitter.Segment) -> ChatStreamEvent {
        switch segment {
        case .text(let text): return .textDelta(itemID: messageID, delta: text)
        case .reasoning(let text): return appendReasoning(text)
        }
    }

    private mutating func appendReasoning(_ text: String) -> ChatStreamEvent {
        if reasoningStartedAt == nil { reasoningStartedAt = Date() }
        reasoningText += text
        return .reasoningTextDelta(itemID: reasoningID, delta: text)
    }

    private mutating func handleToolCallDelta(_ call: JSONValue, fallbackIndex: Int) -> [ChatStreamEvent] {
        let index = call["index"]?.intValue ?? fallbackIndex
        var pending = toolCalls[index] ?? PendingToolCall(itemID: "", callID: "", name: "", arguments: "", started: false, completed: false)
        guard !pending.completed else { return [] }
        if let id = call["id"]?.stringValue, !id.isEmpty, pending.callID.isEmpty { pending.callID = id }
        if !pending.started, let name = call["function"]?["name"]?.stringValue {
            pending.name += name
        }
        var events: [ChatStreamEvent] = []
        if !pending.started, !pending.name.isEmpty {
            if pending.callID.isEmpty { pending.callID = "call_\(index)_\(UUID().uuidString.prefix(8))" }
            pending.itemID = "fc_\(pending.callID)"
            pending.started = true
            events.append(.toolCallStarted(itemID: pending.itemID, callID: pending.callID, name: pending.name))
            if !pending.arguments.isEmpty {
                events.append(.toolCallArgumentsDelta(itemID: pending.itemID, delta: pending.arguments))
            }
        }
        if let arguments = call["function"]?["arguments"]?.stringValue, !arguments.isEmpty {
            pending.arguments += arguments
            if pending.started {
                events.append(.toolCallArgumentsDelta(itemID: pending.itemID, delta: arguments))
            }
        }
        toolCalls[index] = pending
        return events
    }

    private mutating func completeToolCalls() -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = []
        for index in toolCalls.keys.sorted() {
            guard var pending = toolCalls[index], !pending.completed else { continue }
            pending.completed = true
            if !pending.started {
                if pending.callID.isEmpty { pending.callID = "call_\(index)_\(UUID().uuidString.prefix(8))" }
                pending.itemID = "fc_\(pending.callID)"
                pending.started = true
                events.append(.toolCallStarted(itemID: pending.itemID, callID: pending.callID, name: pending.name))
            }
            toolCalls[index] = pending
            events.append(.toolCallCompleted(ToolCallItem(
                id: pending.itemID,
                callID: pending.callID,
                name: pending.name,
                argumentsJSON: pending.arguments.isEmpty ? "{}" : pending.arguments,
                origin: .client,
                status: .completed
            )))
        }
        return events
    }
}
