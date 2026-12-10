import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

/// Native Gemini API transport (`generateContent` / `streamGenerateContent`) with thinking and function calling.
public struct GeminiTransport: ChatTransport {
    public var auth: any AuthProvider
    public var baseURL: URL
    public var streaming: Bool
    public var httpClient: any HTTPClient

    public init(
        auth: any AuthProvider,
        baseURL: URL = URL(string: "https://generativelanguage.googleapis.com/v1beta")!,
        streaming: Bool = true,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.auth = auth
        self.baseURL = baseURL
        self.streaming = streaming
        self.httpClient = httpClient
    }

    public func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let transport = self
        return .chatEvents { continuation in
            let urlRequest = try await transport.makeURLRequest(for: request)
            var parser = GeminiResponseParser()
            if transport.streaming {
                let body = try await transport.httpClient.checkedStream(for: urlRequest)
                for try await event in body.serverSentEvents() {
                    guard !event.isDone, let chunk = JSONValue.parse(event.data) else { continue }
                    for output in try parser.consume(chunk) {
                        continuation.yield(output)
                    }
                }
            } else {
                let data = try await transport.httpClient.checkedData(for: urlRequest)
                guard let chunk = JSONValue.parse(data) else {
                    throw ChatError(.invalidResponse, diagnostic: "Gemini returned a body that is not JSON")
                }
                for output in try parser.consume(chunk) {
                    continuation.yield(output)
                }
            }
            for output in try parser.finish() {
                continuation.yield(output)
            }
        }
    }

    public func makeURLRequest(for request: ChatRequest) async throws -> URLRequest {
        var model = request.model
        if model.hasPrefix("models/") { model.removeFirst("models/".count) }
        let method = streaming ? "streamGenerateContent" : "generateContent"
        var url = baseURL.appendingEndpointPath("models/\(model):\(method)")
        if streaming {
            url.append(queryItems: [URLQueryItem(name: "alt", value: "sse")])
        }
        let body = Data(Self.requestBody(for: request).jsonString().utf8)
        let urlRequest = URLRequest.jsonPost(url: url, body: body, accept: streaming ? "text/event-stream" : "application/json")
        return try await auth.authorize(urlRequest, scheme: .gemini)
    }

    // MARK: - Request encoding

    /// Thinking budgets for Gemini 2.x, which predates `thinkingLevel`.
    public static func thinkingBudget(for effort: ReasoningEffort?) -> Int? {
        switch effort {
        case .minimal?, .low?: return 1_024
        case .medium?: return 8_192
        case .high?: return 24_576
        case .xhigh?, .max?: return 32_768
        case ReasoningEffort.none?: return 0
        case nil: return nil
        }
    }

    /// The `thinkingLevel` value for Gemini 3 and later. Those models can't turn thinking off, so Off
    /// becomes the lowest level, and Max becomes the highest.
    public static func thinkingLevel(for effort: ReasoningEffort) -> String {
        switch effort {
        case .none, .minimal: return "minimal"
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .xhigh, .max: return "xhigh"
        }
    }

    /// Gemini 1.x and 2.x take a token budget; later models take a named level.
    public static func usesThinkingBudget(model: String) -> Bool {
        let name = model.split(separator: "/").last.map(String.init) ?? model
        return name.hasPrefix("gemini-2") || name.hasPrefix("gemini-1")
    }

    public static func requestBody(for request: ChatRequest) -> JSONValue {
        var systemParts: [String] = []
        if let instructions = request.instructions?.trimmingCharacters(in: .whitespacesAndNewlines), !instructions.isEmpty {
            systemParts.append(instructions)
        }

        var contents: [(role: String, parts: [JSONValue])] = []
        var pendingSignature: String?
        func append(_ role: String, _ parts: [JSONValue]) {
            guard !parts.isEmpty else { return }
            var parts = parts
            if role == "model", let signature = pendingSignature, case .object(var first) = parts[0] {
                first["thoughtSignature"] = .string(signature)
                parts[0] = .object(first)
                pendingSignature = nil
            }
            if let last = contents.last, last.role == role {
                contents[contents.count - 1].parts += parts
            } else {
                contents.append((role, parts))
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
                    append("user", message.parts.compactMap(userPart))
                case .assistant:
                    let text = message.text
                    if !text.isEmpty { append("model", [["text": .string(text)]]) }
                }
            case .reasoning(let reasoning):
                if let signature = reasoning.encryptedContent, !signature.isEmpty {
                    pendingSignature = signature
                }
            case .toolCall(let call):
                if call.origin.isServerSide { continue }
                let args: JSONValue
                if let parsed = call.arguments, case .object = parsed {
                    args = parsed
                } else {
                    args = .object([:])
                }
                append("model", [["functionCall": ["name": .string(call.name), "args": args]]])
            case .toolResult(let result):
                if serverCallIDs.contains(result.callID) { continue }
                append("user", [["functionResponse": ["name": .string(result.name), "response": ["content": .string(result.output)]]]])
            case .artifact:
                continue
            }
        }

        var body: [String: JSONValue] = [
            "contents": .array(contents.map { ["role": .string($0.role), "parts": .array($0.parts)] })
        ]
        if !systemParts.isEmpty {
            body["systemInstruction"] = ["parts": [["text": .string(systemParts.joined(separator: "\n\n"))]]]
        }
        if !request.tools.isEmpty {
            body["tools"] = [[
                "functionDeclarations": .array(request.tools.map { tool in
                    [
                        "name": .string(tool.name),
                        "description": .string(tool.description),
                        "parameters": cleanSchema(tool.parameters.jsonValue)
                    ]
                })
            ]]
            let mode: JSONValue
            switch request.toolChoice {
            case .auto: mode = ["mode": "AUTO"]
            case .none: mode = ["mode": "NONE"]
            case .required: mode = ["mode": "ANY"]
            case .function(let name): mode = ["mode": "ANY", "allowedFunctionNames": [.string(name)]]
            }
            body["toolConfig"] = ["functionCallingConfig": mode]
        }
        var generationConfig: [String: JSONValue] = [:]
        if let effort = request.reasoningEffort {
            if usesThinkingBudget(model: request.model) {
                if let budget = thinkingBudget(for: effort) {
                    generationConfig["thinkingConfig"] = ["thinkingBudget": .number(Double(budget)), "includeThoughts": .bool(budget > 0)]
                }
            } else {
                generationConfig["thinkingConfig"] = ["thinkingLevel": .string(thinkingLevel(for: effort)), "includeThoughts": true]
            }
        }
        if let temperature = request.temperature {
            generationConfig["temperature"] = .number(temperature)
        }
        if let maxOutputTokens = request.maxOutputTokens {
            generationConfig["maxOutputTokens"] = .number(Double(maxOutputTokens))
        }
        if !generationConfig.isEmpty {
            body["generationConfig"] = .object(generationConfig)
        }
        return .object(body)
    }

    private static let unsupportedSchemaKeys: Set<String> = ["additionalProperties", "strict", "$schema"]

    /// Removes JSON Schema keywords Gemini rejects. Property names inside `properties` are kept as is.
    static func cleanSchema(_ schema: JSONValue) -> JSONValue {
        switch schema {
        case .object(let object):
            var cleaned: [String: JSONValue] = [:]
            for (key, value) in object where !unsupportedSchemaKeys.contains(key) {
                if key == "properties", case .object(let properties) = value {
                    cleaned[key] = .object(properties.mapValues(cleanSchema))
                } else {
                    cleaned[key] = cleanSchema(value)
                }
            }
            return .object(cleaned)
        case .array(let array):
            return .array(array.map(cleanSchema))
        default:
            return schema
        }
    }

    private static func userPart(_ part: MessagePart) -> JSONValue? {
        switch part {
        case .text(let text):
            return text.isEmpty ? nil : ["text": .string(text)]
        case .image(let attachment), .file(let attachment), .audio(let attachment):
            guard let data = attachment.data else { return nil }
            return ["inlineData": ["mimeType": .string(attachment.mimeType), "data": .string(data.base64EncodedString())]]
        case .citation:
            return nil
        }
    }
}

/// Converts Gemini `GenerateContentResponse` chunks into canonical `ChatStreamEvent`s.
public struct GeminiResponseParser: Sendable {
    private static let log = OpenChatLog(category: "GeminiTransport")

    private var responseKey: String?
    private var startedResponse = false
    private var reasoningIndex = 0
    private var reasoningText = ""
    private var reasoningStartedAt: Date?
    private var callCount = 0
    private var usage: TokenUsage?
    private var finishReason: FinishReason?

    public init() {}

    private var key: String {
        responseKey ?? "gemini"
    }

    private var reasoningItemID: String {
        "\(key)_reasoning_\(reasoningIndex)"
    }

    public mutating func consume(_ chunk: JSONValue) throws -> [ChatStreamEvent] {
        if let error = chunk["error"] {
            let code = error["code"]?.intValue ?? 0
            let message = error["message"]?.stringValue ?? ""
            Self.log.error("Gemini error \(code): \(message)")
            throw code > 0 ? ChatError.http(status: code, body: message) : ChatError(.unknown, diagnostic: "Gemini error: \(message)")
        }
        if let blockReason = chunk["promptFeedback"]?["blockReason"]?.stringValue {
            throw ChatError(.contentFiltered, diagnostic: "Gemini blocked the prompt: \(blockReason)")
        }

        var events: [ChatStreamEvent] = []
        if !startedResponse {
            startedResponse = true
            responseKey = chunk["responseId"]?.stringValue
            events.append(.responseStarted(responseID: responseKey, model: chunk["modelVersion"]?.stringValue))
        }

        if let metadata = chunk["usageMetadata"] {
            usage = TokenUsage(
                inputTokens: metadata["promptTokenCount"]?.intValue ?? 0,
                outputTokens: (metadata["candidatesTokenCount"]?.intValue ?? 0) + (metadata["thoughtsTokenCount"]?.intValue ?? 0),
                reasoningTokens: metadata["thoughtsTokenCount"]?.intValue ?? 0,
                cachedInputTokens: metadata["cachedContentTokenCount"]?.intValue ?? 0
            )
        }

        guard let candidate = chunk["candidates"]?[0] else { return events }
        for part in candidate["content"]?["parts"]?.arrayValue ?? [] {
            let signature = part["thoughtSignature"]?.stringValue
            if part["thought"]?.boolValue == true {
                if let text = part["text"]?.stringValue, !text.isEmpty {
                    if reasoningStartedAt == nil { reasoningStartedAt = Date() }
                    reasoningText += text
                    events.append(.reasoningSummaryDelta(itemID: reasoningItemID, delta: text))
                }
                continue
            }
            // A signature on a non-thought part closes the current reasoning so it precedes that part in history.
            if signature != nil || (reasoningStartedAt != nil && (part["text"] != nil || part["functionCall"] != nil)) {
                if let completed = completeReasoning(signature: signature) {
                    events.append(completed)
                }
            }
            if let call = part["functionCall"] {
                let name = call["name"]?.stringValue ?? ""
                let callID = call["id"]?.stringValue ?? "\(key)_call_\(callCount)"
                callCount += 1
                let args = call["args"] ?? .object([:])
                events.append(.toolCallStarted(itemID: callID, callID: callID, name: name))
                events.append(.toolCallCompleted(ToolCallItem(id: callID, callID: callID, name: name, argumentsJSON: args.jsonString())))
            } else if let text = part["text"]?.stringValue, !text.isEmpty {
                events.append(.textDelta(itemID: "\(key)_text", delta: text))
            }
        }
        if let reason = candidate["finishReason"]?.stringValue {
            finishReason = FinishReason(providerValue: reason)
        }
        return events
    }

    public mutating func finish() throws -> [ChatStreamEvent] {
        guard startedResponse else {
            throw ChatError(.invalidResponse, diagnostic: "Gemini stream ended without any response")
        }
        var events: [ChatStreamEvent] = []
        if let completed = completeReasoning(signature: nil) {
            events.append(completed)
        }
        if let usage { events.append(.usage(usage)) }
        var reason = finishReason ?? .stop
        if reason == .stop && callCount > 0 { reason = .toolCalls }
        events.append(.completed(responseID: responseKey, finishReason: reason))
        return events
    }

    private mutating func completeReasoning(signature: String?) -> ChatStreamEvent? {
        guard reasoningStartedAt != nil || signature != nil else { return nil }
        let item = ReasoningItem(
            id: reasoningItemID,
            summary: reasoningText.isEmpty ? [] : [reasoningText],
            encryptedContent: signature,
            status: .completed,
            startedAt: reasoningStartedAt ?? Date(),
            completedAt: Date()
        )
        reasoningIndex += 1
        reasoningText = ""
        reasoningStartedAt = nil
        return .reasoningCompleted(item)
    }
}
