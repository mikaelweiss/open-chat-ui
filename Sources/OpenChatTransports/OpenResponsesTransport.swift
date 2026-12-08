import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels

/// Open Responses wire format: `POST /responses` with semantic SSE events.
public struct OpenResponsesTransport: ChatTransport {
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
        baseURL.appendingEndpointPath("responses")
    }

    public func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let url = url
        let auth = auth
        let headers = extraHeaders
        let client = httpClient
        return .chatEvents { continuation in
            let urlRequest = try await WireSupport.makeStreamingRequest(url: url, body: Self.requestBody(for: request), extraHeaders: headers, auth: auth)
            let body = try await client.checkedStream(for: urlRequest)
            var parser = OpenResponsesEventParser()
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
            "input": .array(inputItems(for: request.items)),
            "stream": true,
            "store": .bool(request.store)
        ]
        if let instructions = request.instructions, !instructions.isEmpty {
            body["instructions"] = .string(instructions)
        }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                [
                    "type": "function",
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "parameters": tool.parameters.jsonValue,
                    "strict": .bool(tool.strict)
                ]
            })
            body["tool_choice"] = toolChoice(request.toolChoice)
        }
        if let effort = request.reasoningEffort {
            var reasoning: [String: JSONValue] = ["effort": .string(effort.rawValue)]
            if effort != ReasoningEffort.none { reasoning["summary"] = "auto" }
            body["reasoning"] = .object(reasoning)
        }
        switch request.historyMode {
        case .stateless:
            if !request.store { body["include"] = ["reasoning.encrypted_content"] }
        case .statefulPreviousResponseID:
            if let previous = request.previousResponseID { body["previous_response_id"] = .string(previous) }
        }
        if let temperature = request.temperature { body["temperature"] = .number(temperature) }
        if let maxOutputTokens = request.maxOutputTokens { body["max_output_tokens"] = .number(Double(maxOutputTokens)) }
        if !request.metadata.isEmpty { body["metadata"] = .object(request.metadata.mapValues(JSONValue.string)) }
        return .object(body)
    }

    static func toolChoice(_ choice: ToolChoice) -> JSONValue {
        switch choice {
        case .auto: return "auto"
        case .none: return "none"
        case .required: return "required"
        case .function(let name): return ["type": "function", "name": .string(name)]
        }
    }

    static func inputItems(for items: [ChatItem]) -> [JSONValue] {
        items.compactMap { item -> JSONValue? in
            switch item {
            case .message(let message):
                return messageItem(message)
            case .reasoning(let reasoning):
                guard let encrypted = reasoning.encryptedContent else { return nil }
                return [
                    "type": "reasoning",
                    "id": .string(reasoning.id),
                    "summary": .array(reasoning.summary.map { ["type": "summary_text", "text": .string($0)] }),
                    "encrypted_content": .string(encrypted)
                ]
            case .toolCall(let call):
                if case .server = call.origin { return nil }
                return [
                    "type": "function_call",
                    "call_id": .string(call.callID),
                    "name": .string(call.name),
                    "arguments": .string(call.argumentsJSON)
                ]
            case .toolResult(let result):
                return [
                    "type": "function_call_output",
                    "call_id": .string(result.callID),
                    "output": .string(result.output)
                ]
            case .artifact:
                return nil
            }
        }
    }

    static func messageItem(_ message: MessageItem) -> JSONValue? {
        switch message.role {
        case .assistant:
            let text = message.text
            guard !text.isEmpty else { return nil }
            return [
                "type": "message",
                "role": "assistant",
                "content": [["type": "output_text", "text": .string(text)]]
            ]
        case .user, .system, .developer:
            let content = inputContent(for: message)
            guard !content.isEmpty else { return nil }
            return [
                "type": "message",
                "role": .string(message.role.rawValue),
                "content": .array(content)
            ]
        }
    }

    static func inputContent(for message: MessageItem) -> [JSONValue] {
        message.parts.compactMap { part -> JSONValue? in
            switch part {
            case .text(let text):
                return ["type": "input_text", "text": .string(text)]
            case .image(let attachment):
                guard let url = attachment.dataURL ?? attachment.url?.absoluteString else { return nil }
                return ["type": "input_image", "image_url": .string(url)]
            case .file(let attachment):
                if let dataURL = attachment.dataURL {
                    return ["type": "input_file", "filename": .string(attachment.filename), "file_data": .string(dataURL)]
                }
                if let url = attachment.url {
                    return ["type": "input_file", "file_url": .string(url.absoluteString)]
                }
                return nil
            case .audio:
                WireSupport.log.info("Skipping audio attachment: Open Responses input does not accept audio parts")
                return nil
            case .citation:
                return nil
            }
        }
    }
}

/// Turns Open Responses SSE events into canonical `ChatStreamEvent`s.
public struct OpenResponsesEventParser: Sendable {
    public private(set) var responseID: String?
    private var started = false
    private var finished = false
    private var sawFunctionCall = false
    private var startedToolItems: Set<String> = []

    public init() {}

    public mutating func handle(_ event: SSEEvent) throws -> [ChatStreamEvent] {
        guard !event.isDone, !finished else { return [] }
        guard let json = JSONValue.parse(event.data) else {
            WireSupport.log.error("Ignoring malformed Open Responses event: \(event.data.prefix(200))")
            return []
        }
        let type = json["type"]?.stringValue ?? event.event ?? ""
        switch type {
        case "response.created", "response.in_progress":
            return startIfNeeded(json["response"])
        case "response.output_item.added":
            guard let item = json["item"], item["type"]?.stringValue == "function_call" else { return [] }
            return startToolCall(item)
        case "response.output_text.delta":
            guard let itemID = json["item_id"]?.stringValue, let delta = json["delta"]?.stringValue else { return [] }
            return [.textDelta(itemID: itemID, delta: delta)]
        case "response.reasoning_summary_text.delta":
            guard let itemID = json["item_id"]?.stringValue, let delta = json["delta"]?.stringValue else { return [] }
            return [.reasoningSummaryDelta(itemID: itemID, delta: delta)]
        case "response.reasoning_text.delta":
            guard let itemID = json["item_id"]?.stringValue, let delta = json["delta"]?.stringValue else { return [] }
            return [.reasoningTextDelta(itemID: itemID, delta: delta)]
        case "response.function_call_arguments.delta":
            guard let itemID = json["item_id"]?.stringValue, let delta = json["delta"]?.stringValue else { return [] }
            return [.toolCallArgumentsDelta(itemID: itemID, delta: delta)]
        case "response.output_item.done":
            guard let item = json["item"] else { return [] }
            return completeItem(item)
        case "response.output_text.annotation.added":
            guard let itemID = json["item_id"]?.stringValue, let annotation = json["annotation"],
                  annotation["type"]?.stringValue == "url_citation" else { return [] }
            let url = annotation["url"]?.stringValue.flatMap(URL.init(string:))
            let title = annotation["title"]?.stringValue ?? url?.host() ?? "Source"
            let start = annotation["start_index"]?.intValue
            let end = annotation["end_index"]?.intValue
            let id = "\(itemID)-\(start ?? 0)-\(url?.absoluteString ?? title)"
            return [.citation(itemID: itemID, Citation(id: id, title: title, url: url, startIndex: start, endIndex: end))]
        case "response.completed", "response.incomplete":
            return complete(json["response"], incomplete: type == "response.incomplete")
        case "response.failed":
            finished = true
            let error = json["response"]?["error"] ?? json
            throw ProviderErrorMapping.error(from: error)
        case "error":
            finished = true
            throw ProviderErrorMapping.error(from: json)
        default:
            return []
        }
    }

    /// Call when the byte stream ends. Emits `completed` if the server never sent a terminal event.
    public mutating func finish() -> [ChatStreamEvent] {
        guard !finished else { return [] }
        finished = true
        return [.completed(responseID: responseID, finishReason: sawFunctionCall ? .toolCalls : .stop)]
    }

    private mutating func startIfNeeded(_ response: JSONValue?) -> [ChatStreamEvent] {
        if let id = response?["id"]?.stringValue { responseID = id }
        guard !started else { return [] }
        started = true
        return [.responseStarted(responseID: responseID, model: response?["model"]?.stringValue)]
    }

    private mutating func startToolCall(_ item: JSONValue) -> [ChatStreamEvent] {
        let callID = item["call_id"]?.stringValue ?? item["id"]?.stringValue ?? UUID().uuidString
        let itemID = item["id"]?.stringValue ?? callID
        guard !startedToolItems.contains(itemID) else { return [] }
        startedToolItems.insert(itemID)
        sawFunctionCall = true
        return [.toolCallStarted(itemID: itemID, callID: callID, name: item["name"]?.stringValue ?? "")]
    }

    private mutating func completeItem(_ item: JSONValue) -> [ChatStreamEvent] {
        switch item["type"]?.stringValue {
        case "reasoning":
            let summary = item["summary"]?.arrayValue?.compactMap { $0["text"]?.stringValue } ?? []
            let content = item["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.joined() ?? ""
            let reasoning = ReasoningItem(
                id: item["id"]?.stringValue ?? UUID().uuidString,
                summary: summary,
                content: content,
                encryptedContent: item["encrypted_content"]?.stringValue,
                status: .completed,
                completedAt: Date()
            )
            return [.reasoningCompleted(reasoning)]
        case "function_call":
            var events = startToolCall(item)
            let callID = item["call_id"]?.stringValue ?? item["id"]?.stringValue ?? UUID().uuidString
            let call = ToolCallItem(
                id: item["id"]?.stringValue ?? callID,
                callID: callID,
                name: item["name"]?.stringValue ?? "",
                argumentsJSON: item["arguments"]?.stringValue ?? "{}",
                origin: .client,
                status: .completed
            )
            events.append(.toolCallCompleted(call))
            return events
        default:
            return []
        }
    }

    private mutating func complete(_ response: JSONValue?, incomplete: Bool) -> [ChatStreamEvent] {
        var events = startIfNeeded(response)
        finished = true
        if let usage = response?["usage"], usage.objectValue != nil {
            events.append(.usage(WireSupport.usage(
                input: usage["input_tokens"],
                output: usage["output_tokens"],
                cached: usage["input_tokens_details"]?["cached_tokens"],
                reasoning: usage["output_tokens_details"]?["reasoning_tokens"]
            )))
        }
        let reason: FinishReason
        if incomplete {
            reason = response?["incomplete_details"]?["reason"]?.stringValue == "content_filter" ? .contentFilter : .length
        } else {
            reason = sawFunctionCall ? .toolCalls : .stop
        }
        events.append(.completed(responseID: responseID, finishReason: reason))
        return events
    }
}
