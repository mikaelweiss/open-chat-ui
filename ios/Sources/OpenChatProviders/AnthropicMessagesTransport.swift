import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

/// How the transport asks Claude to think.
public enum AnthropicThinkingControl: Sendable, Hashable {
    /// `output_config.effort`, for Claude models from Opus 4.5 on.
    case effort
    /// Extended thinking with `budget_tokens`, for older models.
    case budgetTokens
}

/// Native Anthropic Messages API transport (`POST /v1/messages`) with extended thinking and tool use.
public struct AnthropicMessagesTransport: ChatTransport {
    public var auth: any AuthProvider
    public var baseURL: URL
    public var apiVersion: String
    public var maxTokens: Int
    public var thinkingControl: AnthropicThinkingControl
    public var httpClient: any HTTPClient

    public init(
        auth: any AuthProvider,
        baseURL: URL = URL(string: "https://api.anthropic.com/v1")!,
        apiVersion: String = "2023-06-01",
        maxTokens: Int = 8_192,
        thinkingControl: AnthropicThinkingControl = .effort,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.auth = auth
        self.baseURL = baseURL
        self.apiVersion = apiVersion
        self.maxTokens = maxTokens
        self.thinkingControl = thinkingControl
        self.httpClient = httpClient
    }

    public func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let transport = self
        return .chatEvents { continuation in
            let urlRequest = try await transport.makeURLRequest(for: request)
            let body = try await transport.httpClient.checkedStream(for: urlRequest)
            var parser = AnthropicStreamParser()
            for try await event in body.serverSentEvents() {
                for output in try parser.consume(event) {
                    continuation.yield(output)
                }
                if parser.isFinished { break }
            }
            for output in try parser.finish() {
                continuation.yield(output)
            }
        }
    }

    public func makeURLRequest(for request: ChatRequest) async throws -> URLRequest {
        let body = Self.requestBody(for: request, maxTokens: maxTokens, thinkingControl: thinkingControl)
        let data = Data(body.jsonString().utf8)
        let urlRequest = URLRequest.jsonPost(
            url: baseURL.appendingEndpointPath("messages"),
            body: data,
            accept: "text/event-stream",
            headers: ["anthropic-version": apiVersion]
        )
        return try await auth.authorize(urlRequest, scheme: .anthropic)
    }

    // MARK: - Request encoding

    /// Prefix that marks a reasoning item's opaque blob as a `redacted_thinking` payload rather than a signature.
    static let redactedPrefix = "anthropic-redacted:"

    /// Thinking budgets for models that predate the `effort` parameter.
    public static func thinkingBudget(for effort: ReasoningEffort?) -> Int? {
        switch effort {
        case .minimal?, .low?: return 2_048
        case .medium?: return 8_192
        case .high?: return 24_576
        case .xhigh?, .max?: return 32_000
        case ReasoningEffort.none?, nil: return nil
        }
    }

    /// The `output_config.effort` value. Anthropic has no "minimal", so it maps to "low".
    public static func effortValue(for effort: ReasoningEffort) -> String? {
        switch effort {
        case .none: return nil
        case .minimal, .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .xhigh: return "xhigh"
        case .max: return "max"
        }
    }

    public static func requestBody(for request: ChatRequest, maxTokens: Int, thinkingControl: AnthropicThinkingControl = .effort) -> JSONValue {
        var systemParts: [String] = []
        if let instructions = request.instructions?.trimmingCharacters(in: .whitespacesAndNewlines), !instructions.isEmpty {
            systemParts.append(instructions)
        }

        var turns: [(role: String, blocks: [JSONValue])] = []
        func append(_ role: String, _ blocks: [JSONValue]) {
            guard !blocks.isEmpty else { return }
            if let last = turns.last, last.role == role {
                turns[turns.count - 1].blocks += blocks
            } else {
                turns.append((role, blocks))
            }
        }

        let serverCallIDs = request.items.serverToolCallIDs
        for item in request.items {
            switch item {
            case .message(let message):
                switch message.role {
                case .system, .developer:
                    let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { systemParts.append(text) }
                case .user:
                    append("user", message.parts.compactMap(userBlock))
                case .assistant:
                    let text = message.text
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        append("assistant", [["type": "text", "text": .string(text)]])
                    }
                }
            case .reasoning(let reasoning):
                guard let blob = reasoning.encryptedContent, !blob.isEmpty else { continue }
                if blob.hasPrefix(redactedPrefix) {
                    append("assistant", [["type": "redacted_thinking", "data": .string(String(blob.dropFirst(redactedPrefix.count)))]])
                } else {
                    append("assistant", [["type": "thinking", "thinking": .string(reasoning.content), "signature": .string(blob)]])
                }
            case .toolCall(let call):
                if call.origin.isServerSide { continue }
                let input: JSONValue
                if let parsed = call.arguments, case .object = parsed {
                    input = parsed
                } else {
                    input = .object([:])
                }
                append("assistant", [["type": "tool_use", "id": .string(call.callID), "name": .string(call.name), "input": input]])
            case .toolResult(let result):
                if serverCallIDs.contains(result.callID) { continue }
                var block: [String: JSONValue] = [
                    "type": "tool_result",
                    "tool_use_id": .string(result.callID),
                    "content": .string(result.output)
                ]
                if result.isError { block["is_error"] = true }
                append("user", [.object(block)])
            case .artifact:
                continue
            }
        }

        let budget = thinkingControl == .budgetTokens ? thinkingBudget(for: request.reasoningEffort) : nil
        var tokens = request.maxOutputTokens ?? maxTokens
        if let budget, tokens <= budget {
            tokens = budget + 4_096
        }

        var body: [String: JSONValue] = [
            "model": .string(request.model),
            "max_tokens": .number(Double(tokens)),
            "stream": true,
            "messages": .array(turns.map { ["role": .string($0.role), "content": .array($0.blocks)] })
        ]
        if !systemParts.isEmpty {
            body["system"] = .string(systemParts.joined(separator: "\n\n"))
        }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                [
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "input_schema": tool.parameters.jsonValue
                ]
            })
            switch request.toolChoice {
            case .auto: body["tool_choice"] = ["type": "auto"]
            case .none: body["tool_choice"] = ["type": "none"]
            case .required: body["tool_choice"] = ["type": "any"]
            case .function(let name): body["tool_choice"] = ["type": "tool", "name": .string(name)]
            }
        }
        switch thinkingControl {
        case .budgetTokens:
            if let budget {
                body["thinking"] = ["type": "enabled", "budget_tokens": .number(Double(budget))]
            } else if let temperature = request.temperature {
                body["temperature"] = .number(temperature)
            }
        case .effort:
            if let effort = request.reasoningEffort, let value = effortValue(for: effort) {
                // Thinking stays adaptive, the model default, which fixes the temperature.
                body["output_config"] = ["effort": .string(value)]
            } else {
                if request.reasoningEffort == ReasoningEffort.none {
                    body["thinking"] = ["type": "disabled"]
                }
                if let temperature = request.temperature {
                    body["temperature"] = .number(temperature)
                }
            }
        }
        return .object(body)
    }

    private static func userBlock(_ part: MessagePart) -> JSONValue? {
        switch part {
        case .text(let text):
            return text.isEmpty ? nil : ["type": "text", "text": .string(text)]
        case .image(let attachment):
            if let data = attachment.data {
                return [
                    "type": "image",
                    "source": ["type": "base64", "media_type": .string(attachment.mimeType), "data": .string(data.base64EncodedString())]
                ]
            }
            if let url = attachment.url, url.scheme?.hasPrefix("http") == true {
                return ["type": "image", "source": ["type": "url", "url": .string(url.absoluteString)]]
            }
            return nil
        case .file(let attachment):
            guard let data = attachment.data else { return nil }
            if attachment.mimeType == "application/pdf" {
                return [
                    "type": "document",
                    "source": ["type": "base64", "media_type": "application/pdf", "data": .string(data.base64EncodedString())],
                    "title": .string(attachment.filename)
                ]
            }
            if attachment.mimeType.hasPrefix("text/") || attachment.mimeType == "application/json" {
                return [
                    "type": "document",
                    "source": ["type": "text", "media_type": "text/plain", "data": .string(String(decoding: data, as: UTF8.self))],
                    "title": .string(attachment.filename)
                ]
            }
            return nil
        case .audio, .citation:
            return nil
        }
    }
}

/// Converts Anthropic Messages SSE events into canonical `ChatStreamEvent`s.
public struct AnthropicStreamParser: Sendable {
    private enum Block: Sendable {
        case text(itemID: String)
        case thinking(itemID: String, content: String, signature: String, startedAt: Date)
        case redactedThinking(itemID: String, data: String)
        case toolUse(itemID: String, callID: String, name: String, arguments: String)
        case other
    }

    private static let log = OpenChatLog(category: "AnthropicMessagesTransport")

    private var responseID: String?
    private var blocks: [Int: Block] = [:]
    private var usage = TokenUsage()
    private var finishReason: FinishReason = .stop
    public private(set) var isFinished = false

    public init() {}

    public mutating func consume(_ event: SSEEvent) throws -> [ChatStreamEvent] {
        guard !isFinished, let json = JSONValue.parse(event.data), case .object = json else { return [] }
        let type = json["type"]?.stringValue ?? event.event ?? ""
        switch type {
        case "message_start":
            let message = json["message"]
            responseID = message?["id"]?.stringValue
            if let input = message?["usage"]?["input_tokens"]?.intValue { usage.inputTokens = input }
            if let cached = message?["usage"]?["cache_read_input_tokens"]?.intValue { usage.cachedInputTokens = cached }
            if let output = message?["usage"]?["output_tokens"]?.intValue { usage.outputTokens = output }
            return [.responseStarted(responseID: responseID, model: message?["model"]?.stringValue)]

        case "content_block_start":
            guard let index = json["index"]?.intValue, let block = json["content_block"] else { return [] }
            let itemID = "\(responseID ?? "msg")_\(index)"
            switch block["type"]?.stringValue {
            case "text":
                blocks[index] = .text(itemID: itemID)
                if let text = block["text"]?.stringValue, !text.isEmpty {
                    return [.textDelta(itemID: itemID, delta: text)]
                }
            case "thinking":
                let initial = block["thinking"]?.stringValue ?? ""
                blocks[index] = .thinking(itemID: itemID, content: initial, signature: block["signature"]?.stringValue ?? "", startedAt: Date())
                if !initial.isEmpty { return [.reasoningTextDelta(itemID: itemID, delta: initial)] }
            case "redacted_thinking":
                blocks[index] = .redactedThinking(itemID: itemID, data: block["data"]?.stringValue ?? "")
            case "tool_use":
                let callID = block["id"]?.stringValue ?? itemID
                let name = block["name"]?.stringValue ?? ""
                blocks[index] = .toolUse(itemID: callID, callID: callID, name: name, arguments: "")
                return [.toolCallStarted(itemID: callID, callID: callID, name: name)]
            default:
                blocks[index] = .other
            }
            return []

        case "content_block_delta":
            guard let index = json["index"]?.intValue, let delta = json["delta"], let block = blocks[index] else { return [] }
            switch (block, delta["type"]?.stringValue) {
            case (.text(let itemID), "text_delta"):
                guard let text = delta["text"]?.stringValue, !text.isEmpty else { return [] }
                return [.textDelta(itemID: itemID, delta: text)]
            case (.thinking(let itemID, let content, let signature, let startedAt), "thinking_delta"):
                guard let text = delta["thinking"]?.stringValue, !text.isEmpty else { return [] }
                blocks[index] = .thinking(itemID: itemID, content: content + text, signature: signature, startedAt: startedAt)
                return [.reasoningTextDelta(itemID: itemID, delta: text)]
            case (.thinking(let itemID, let content, let signature, let startedAt), "signature_delta"):
                let addition = delta["signature"]?.stringValue ?? ""
                blocks[index] = .thinking(itemID: itemID, content: content, signature: signature + addition, startedAt: startedAt)
                return []
            case (.toolUse(let itemID, let callID, let name, let arguments), "input_json_delta"):
                guard let partial = delta["partial_json"]?.stringValue, !partial.isEmpty else { return [] }
                blocks[index] = .toolUse(itemID: itemID, callID: callID, name: name, arguments: arguments + partial)
                return [.toolCallArgumentsDelta(itemID: itemID, delta: partial)]
            default:
                return []
            }

        case "content_block_stop":
            guard let index = json["index"]?.intValue, let block = blocks.removeValue(forKey: index) else { return [] }
            switch block {
            case .thinking(let itemID, let content, let signature, let startedAt):
                let reasoning = ReasoningItem(
                    id: itemID,
                    content: content,
                    encryptedContent: signature.isEmpty ? nil : signature,
                    status: .completed,
                    startedAt: startedAt,
                    completedAt: Date()
                )
                return [.reasoningCompleted(reasoning)]
            case .redactedThinking(let itemID, let data):
                guard !data.isEmpty else { return [] }
                return [.reasoningCompleted(ReasoningItem(id: itemID, encryptedContent: AnthropicMessagesTransport.redactedPrefix + data))]
            case .toolUse(let itemID, let callID, let name, let arguments):
                let trimmed = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let call = ToolCallItem(id: itemID, callID: callID, name: name, argumentsJSON: trimmed.isEmpty ? "{}" : trimmed)
                return [.toolCallCompleted(call)]
            case .text, .other:
                return []
            }

        case "message_delta":
            if let reason = json["delta"]?["stop_reason"]?.stringValue {
                finishReason = FinishReason(providerValue: reason)
            }
            if let output = json["usage"]?["output_tokens"]?.intValue { usage.outputTokens = output }
            return []

        case "message_stop":
            isFinished = true
            return [.usage(usage), .completed(responseID: responseID, finishReason: finishReason)]

        case "error":
            let errorType = json["error"]?["type"]?.stringValue ?? "unknown"
            let message = json["error"]?["message"]?.stringValue ?? ""
            Self.log.error("Anthropic stream error \(errorType): \(message)")
            throw ChatError(Self.kind(forErrorType: errorType), diagnostic: "Anthropic \(errorType): \(message)")

        default:
            return []
        }
    }

    /// Call when the byte stream ends. Throws if the response never completed.
    public mutating func finish() throws -> [ChatStreamEvent] {
        guard isFinished else {
            throw ChatError(.invalidResponse, diagnostic: "Anthropic stream ended before message_stop")
        }
        return []
    }

    static func kind(forErrorType type: String) -> ChatError.Kind {
        switch type {
        case "overloaded_error", "api_error": return .serverUnavailable
        case "rate_limit_error": return .rateLimited
        case "authentication_error": return .unauthorized
        case "permission_error": return .forbidden
        case "not_found_error": return .notFound
        case "request_too_large": return .contextTooLong
        case "invalid_request_error": return .invalidRequest
        default: return .unknown
        }
    }
}
