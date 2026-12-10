import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels

/// Open Responses wire format: `POST /responses` with semantic SSE events.
///
/// Background runs (`ChatRequest.background`) can be re-attached with `resume(runID:afterSequence:)`
/// (`GET /responses/{id}?stream=true`) and stopped with `cancel(runID:)` (`POST /responses/{id}/cancel`).
public struct OpenResponsesTransport: ResumableChatTransport {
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

    public func resume(runID: String, afterSequence: Int?) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let baseURL = baseURL
        let auth = auth
        let headers = extraHeaders
        let client = httpClient
        return .chatEvents { continuation in
            let url = try Self.resumeURL(baseURL: baseURL, runID: runID, afterSequence: afterSequence)
            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "GET"
            urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            for (name, value) in headers {
                urlRequest.setValue(value, forHTTPHeaderField: name)
            }
            urlRequest = try await auth.authorize(urlRequest, scheme: .bearer)
            let body = try await client.checkedStream(for: urlRequest)
            var parser = OpenResponsesEventParser(skippingThrough: afterSequence)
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

    public func cancel(runID: String) async throws {
        var urlRequest = URLRequest(url: try Self.runURL(baseURL: baseURL, runID: runID, action: "cancel"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in extraHeaders {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        urlRequest = try await auth.authorize(urlRequest, scheme: .bearer)
        _ = try await httpClient.checkedData(for: urlRequest)
    }

    // MARK: - Run URLs

    /// Only unreserved ASCII survives unescaped, so an ID can never add path segments, `..`, or a query.
    private static let runIDAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_~")

    /// `{baseURL}/responses/{runID}` plus an optional action segment such as `cancel`.
    static func runURL(baseURL: URL, runID: String, action: String? = nil) throws -> URL {
        guard !runID.isEmpty,
              let encoded = runID.addingPercentEncoding(withAllowedCharacters: runIDAllowed),
              var components = URLComponents(url: baseURL.appendingEndpointPath("responses"), resolvingAgainstBaseURL: false) else {
            throw ChatError(.invalidRequest, diagnostic: "Invalid background run ID")
        }
        var path = components.percentEncodedPath
        if !path.hasSuffix("/") { path += "/" }
        path += encoded
        if let action { path += "/" + action }
        components.percentEncodedPath = path
        guard let url = components.url else {
            throw ChatError(.invalidRequest, diagnostic: "Couldn't build the URL for a background run")
        }
        return url
    }

    /// `{baseURL}/responses/{runID}?stream=true[&starting_after=N]`.
    static func resumeURL(baseURL: URL, runID: String, afterSequence: Int?) throws -> URL {
        let url = try runURL(baseURL: baseURL, runID: runID)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw ChatError(.invalidRequest, diagnostic: "Couldn't build the URL for a background run")
        }
        var query = components.queryItems ?? []
        query.append(URLQueryItem(name: "stream", value: "true"))
        if let afterSequence {
            query.append(URLQueryItem(name: "starting_after", value: String(afterSequence)))
        }
        components.queryItems = query
        guard let resolved = components.url else {
            throw ChatError(.invalidRequest, diagnostic: "Couldn't build the URL for a background run")
        }
        return resolved
    }

    // MARK: - Request body

    public static func requestBody(for request: ChatRequest) -> JSONValue {
        // Background runs only work with stored responses.
        let store = request.store || request.background
        var body: [String: JSONValue] = [
            "model": .string(request.model),
            "input": .array(inputItems(for: request.items)),
            "stream": true,
            "store": .bool(store)
        ]
        if request.background {
            body["background"] = true
        }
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
            if !store { body["include"] = ["reasoning.encrypted_content"] }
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
        // Server-side calls and their outputs live on the server, so neither is sent back.
        let serverCallIDs = items.serverToolCallIDs
        return items.compactMap { item -> JSONValue? in
            switch item {
            case .message(let message):
                return messageItem(message)
            case .reasoning(let reasoning):
                if let providerItem = reasoning.providerItem { return providerItem }
                guard let encrypted = reasoning.encryptedContent else { return nil }
                return [
                    "type": "reasoning",
                    "id": .string(reasoning.id),
                    "summary": .array(reasoning.summary.map { ["type": "summary_text", "text": .string($0)] }),
                    "encrypted_content": .string(encrypted)
                ]
            case .toolCall(let call):
                if call.origin.isServerSide { return nil }
                return [
                    "type": "function_call",
                    "call_id": .string(call.callID),
                    "name": .string(call.name),
                    "arguments": .string(call.argumentsJSON)
                ]
            case .toolResult(let result):
                if serverCallIDs.contains(result.callID) { return nil }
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
    private var lastSequence: Int?

    public init() {}

    /// Ignores events whose `sequence_number` is at or below `sequence`, for resuming a background run
    /// even when the server replays from the start.
    public init(skippingThrough sequence: Int?) {
        self.lastSequence = sequence
    }

    public mutating func handle(_ event: SSEEvent) throws -> [ChatStreamEvent] {
        guard !event.isDone, !finished else { return [] }
        guard let json = JSONValue.parse(event.data) else {
            WireSupport.log.error("Ignoring malformed Open Responses event: \(event.data.prefix(200))")
            return []
        }
        let sequence = json["sequence_number"]?.intValue
        if let sequence, let lastSequence, sequence <= lastSequence { return [] }
        var events = try events(for: json, fallbackType: event.event)
        if let sequence {
            lastSequence = sequence
            // Reported after the event's content, so a stored sequence never skips unapplied output.
            events.append(.sequence(sequence))
        }
        return events
    }

    private mutating func events(for json: JSONValue, fallbackType: String?) throws -> [ChatStreamEvent] {
        let type = json["type"]?.stringValue ?? fallbackType ?? ""
        switch type {
        case "response.created", "response.queued", "response.in_progress":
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
        case "response.completed":
            return complete(json["response"], reason: sawFunctionCall ? .toolCalls : .stop)
        case "response.incomplete":
            let response = json["response"]
            let filtered = response?["incomplete_details"]?["reason"]?.stringValue == "content_filter"
            return complete(response, reason: filtered ? .contentFilter : .length)
        case "response.cancelled":
            return complete(json["response"], reason: .cancelled)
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
                providerItem: item,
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
        case "function_call_output":
            // A function the server ran itself; the result answers the call so the client never runs it.
            guard let callID = item["call_id"]?.stringValue else { return [] }
            let result = ToolResultItem(
                id: item["id"]?.stringValue ?? "\(callID)_output",
                callID: callID,
                name: item["name"]?.stringValue ?? "",
                output: Self.text(item["output"]) ?? ""
            )
            return [.toolResult(result)]
        case "mcp_call":
            let id = item["id"]?.stringValue ?? UUID().uuidString
            let origin = ToolOrigin.mcp(serverID: item["server_label"]?.stringValue ?? "")
            let name = item["name"]?.stringValue ?? "mcp"
            var events: [ChatStreamEvent] = [.toolCallCompleted(Self.serverCall(item, id: id, name: name, arguments: item["arguments"]?.stringValue ?? "{}", origin: origin))]
            if let error = Self.text(item["error"]) {
                events.append(.toolResult(ToolResultItem(id: "\(id)_output", callID: id, name: name, output: error, isError: true)))
            } else if let output = Self.text(item["output"]) {
                events.append(.toolResult(ToolResultItem(id: "\(id)_output", callID: id, name: name, output: output)))
            }
            return events
        case "mcp_approval_request":
            // The server waits for a decision before running this call.
            let id = item["id"]?.stringValue ?? UUID().uuidString
            var call = Self.serverCall(
                item,
                id: id,
                name: item["name"]?.stringValue ?? "mcp",
                arguments: item["arguments"]?.stringValue ?? "{}",
                origin: .mcp(serverID: item["server_label"]?.stringValue ?? "")
            )
            call.approval = .pending
            return [.toolCallCompleted(call)]
        case "web_search_call":
            let id = item["id"]?.stringValue ?? UUID().uuidString
            let arguments = item["action"].map { $0.jsonString() } ?? "{}"
            return [.toolCallCompleted(Self.serverCall(item, id: id, name: "web_search", arguments: arguments, origin: .server))]
        case "code_interpreter_call":
            let id = item["id"]?.stringValue ?? UUID().uuidString
            let arguments = JSONValue.object(["code": item["code"] ?? .null]).jsonString()
            var events: [ChatStreamEvent] = [.toolCallCompleted(Self.serverCall(item, id: id, name: "code_interpreter", arguments: arguments, origin: .server))]
            if let outputs = item["outputs"], outputs.arrayValue?.isEmpty == false {
                events.append(.toolResult(ToolResultItem(id: "\(id)_output", callID: id, name: "code_interpreter", output: outputs.jsonString())))
            }
            return events
        case "file_search_call":
            let id = item["id"]?.stringValue ?? UUID().uuidString
            let arguments = JSONValue.object(["queries": item["queries"] ?? .array([])]).jsonString()
            var events: [ChatStreamEvent] = [.toolCallCompleted(Self.serverCall(item, id: id, name: "file_search", arguments: arguments, origin: .server))]
            if let results = item["results"], results.arrayValue != nil {
                events.append(.toolResult(ToolResultItem(id: "\(id)_output", callID: id, name: "file_search", output: results.jsonString())))
            }
            return events
        default:
            return []
        }
    }

    private static func serverCall(_ item: JSONValue, id: String, name: String, arguments: String, origin: ToolOrigin) -> ToolCallItem {
        let status = item["status"]?.stringValue.flatMap(ItemStatus.init(rawValue:)) ?? .completed
        return ToolCallItem(id: id, callID: id, name: name, argumentsJSON: arguments, origin: origin, status: status)
    }

    /// A string field as is, or any other JSON value as JSON text. `null` and missing fields are `nil`.
    private static func text(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if case .null = value { return nil }
        return value.stringValue ?? value.jsonString()
    }

    private mutating func complete(_ response: JSONValue?, reason: FinishReason) -> [ChatStreamEvent] {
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
        events.append(.completed(responseID: responseID, finishReason: reason))
        return events
    }
}
