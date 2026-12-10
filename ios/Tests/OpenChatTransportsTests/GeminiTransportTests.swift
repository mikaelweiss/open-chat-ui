import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
import OpenChatTransports
import OpenChatProviders

@Suite("GeminiTransport")
struct GeminiTransportTests {
    static let recordedStream = """
    data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Looking up the forecast.","thought":true}]}}],"responseId":"resp_g1","modelVersion":"gemini-test"}

    data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"get_weather","args":{"city":"Kyoto"}},"thoughtSignature":"sig-g"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":20,"candidatesTokenCount":8,"thoughtsTokenCount":12,"cachedContentTokenCount":4},"responseId":"resp_g1"}

    """

    static func collect(_ stream: AsyncThrowingStream<ChatStreamEvent, any Error>) async throws -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    @Test func requestBodyMapsRolesToolsAndSignatures() throws {
        let photo = ChatAttachment(kind: .image, filename: "p.jpg", mimeType: "image/jpeg", data: Data([9, 9]))
        let schema = JSONSchemaValue.object(
            properties: [
                "city": .string(description: "City"),
                "strict": .boolean(),
                "filters": .object(properties: ["open": .boolean()])
            ],
            required: ["city"]
        )
        let request = ChatRequest(
            model: "gemini-2.5-flash",
            items: [
                .message(MessageItem(role: .developer, text: "Use metric units.")),
                .message(MessageItem(role: .user, parts: [.text("Weather?"), .image(photo)])),
                .reasoning(ReasoningItem(summary: ["Need a tool."], encryptedContent: "sig-g")),
                .toolCall(ToolCallItem(callID: "c1", name: "get_weather", argumentsJSON: #"{"city":"Kyoto"}"#)),
                .toolResult(ToolResultItem(callID: "c1", name: "get_weather", output: #"{"temp":21}"#)),
                .message(MessageItem(role: .assistant, text: "It is 21 degrees."))
            ],
            instructions: "Be concise.",
            tools: [ChatToolDefinition(name: "get_weather", description: "Weather", parameters: schema, strict: true)],
            reasoningEffort: .medium,
            maxOutputTokens: 2_000
        )
        let body = GeminiTransport.requestBody(for: request)

        #expect(body["systemInstruction"]?["parts"]?[0]?["text"]?.stringValue == "Be concise.\n\nUse metric units.")

        let contents = try #require(body["contents"]?.arrayValue)
        #expect(contents.map { $0["role"]?.stringValue } == ["user", "model", "user", "model"])
        #expect(contents[0]["parts"]?[1]?["inlineData"]?["mimeType"]?.stringValue == "image/jpeg")
        #expect(contents[1]["parts"]?[0]?["functionCall"]?["args"]?["city"]?.stringValue == "Kyoto")
        #expect(contents[1]["parts"]?[0]?["thoughtSignature"]?.stringValue == "sig-g")
        #expect(contents[2]["parts"]?[0]?["functionResponse"]?["name"]?.stringValue == "get_weather")
        #expect(contents[2]["parts"]?[0]?["functionResponse"]?["response"]?["content"]?.stringValue == #"{"temp":21}"#)
        #expect(contents[3]["parts"]?[0]?["thoughtSignature"] == nil)

        let parameters = try #require(body["tools"]?[0]?["functionDeclarations"]?[0]?["parameters"])
        #expect(parameters["additionalProperties"] == nil)
        #expect(parameters["properties"]?["filters"]?["additionalProperties"] == nil)
        #expect(parameters["properties"]?["strict"]?["type"]?.stringValue == "boolean")
        #expect(parameters["required"] == ["city"])

        #expect(body["generationConfig"]?["thinkingConfig"]?["thinkingBudget"]?.intValue == 8_192)
        #expect(body["generationConfig"]?["thinkingConfig"]?["includeThoughts"]?.boolValue == true)
        #expect(body["generationConfig"]?["maxOutputTokens"]?.intValue == 2_000)
    }

    @Test func reasoningOffSendsZeroBudget() {
        let body = GeminiTransport.requestBody(for: ChatRequest(model: "gemini-2.5-pro", items: [], reasoningEffort: ReasoningEffort.none))
        #expect(body["generationConfig"]?["thinkingConfig"]?["thinkingBudget"]?.intValue == 0)
        #expect(GeminiTransport.requestBody(for: ChatRequest(model: "m", items: []))["generationConfig"] == nil)
    }

    @Test("Gemini 3 and later get a thinking level instead of a budget", arguments: [
        (ReasoningEffort.none, "minimal"), (.minimal, "minimal"), (.low, "low"), (.medium, "medium"), (.high, "high"), (.xhigh, "xhigh"), (.max, "xhigh")
    ])
    func thinkingLevel(effort: ReasoningEffort, expected: String) {
        let body = GeminiTransport.requestBody(for: ChatRequest(model: "models/gemini-4-neon", items: [], reasoningEffort: effort))
        #expect(body["generationConfig"]?["thinkingConfig"]?["thinkingLevel"]?.stringValue == expected)
        #expect(body["generationConfig"]?["thinkingConfig"]?["thinkingBudget"] == nil)
    }

    @Test func onlyOlderModelsUseBudgets() {
        #expect(GeminiTransport.usesThinkingBudget(model: "gemini-2.5-flash"))
        #expect(GeminiTransport.usesThinkingBudget(model: "models/gemini-2.0-flash-thinking"))
        #expect(!GeminiTransport.usesThinkingBudget(model: "gemini-3.1-pro-preview"))
        #expect(!GeminiTransport.usesThinkingBudget(model: "gemini-4-argon"))
    }

    @Test func streamingRequestTargetsSSEEndpointWithGoogleKeyHeader() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: Self.recordedStream))
        let transport = GeminiTransport(auth: ChatAuth.apiKey("g-key"), httpClient: client)
        _ = try await Self.collect(transport.send(ChatRequest(model: "models/gemini-test", items: [.message(MessageItem(role: .user, text: "Hi"))])))
        let sent = try #require(client.requests.first)
        #expect(sent.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-test:streamGenerateContent?alt=sse")
        #expect(sent.value(forHTTPHeaderField: "x-goog-api-key") == "g-key")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func nonStreamingRequestParsesSingleBody() async throws {
        let json = #"{"candidates":[{"content":{"role":"model","parts":[{"text":"Hello there."}]},"finishReason":"MAX_TOKENS"}],"responseId":"r2"}"#
        let client = MockHTTPClient(response: MockHTTPResponse(text: json))
        let transport = GeminiTransport(auth: ChatAuth.apiKey("g-key"), streaming: false, httpClient: client)
        let events = try await Self.collect(transport.send(ChatRequest(model: "gemini-test", items: [])))
        #expect(client.requests.first?.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-test:generateContent")
        #expect(events.contains(.textDelta(itemID: "r2_text", delta: "Hello there.")))
        #expect(events.last == .completed(responseID: "r2", finishReason: .length))
    }

    @Test func parsesThoughtsFunctionCallsAndUsage() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: Self.recordedStream))
        let transport = GeminiTransport(auth: ChatAuth.apiKey("k"), httpClient: client)
        let events = try await Self.collect(transport.send(ChatRequest(model: "gemini-test", items: [])))

        #expect(events.first == .responseStarted(responseID: "resp_g1", model: "gemini-test"))
        #expect(events.contains(.reasoningSummaryDelta(itemID: "resp_g1_reasoning_0", delta: "Looking up the forecast.")))

        let reasoningIndex = try #require(events.firstIndex { if case .reasoningCompleted = $0 { return true } else { return false } })
        let callIndex = try #require(events.firstIndex { if case .toolCallCompleted = $0 { return true } else { return false } })
        #expect(reasoningIndex < callIndex, "Reasoning must precede the call so its signature replays on the right part")
        if case .reasoningCompleted(let item) = events[reasoningIndex] {
            #expect(item.encryptedContent == "sig-g")
            #expect(item.summaryText == "Looking up the forecast.")
        }
        if case .toolCallCompleted(let call) = events[callIndex] {
            #expect(call.name == "get_weather")
            #expect(call.arguments?["city"]?.stringValue == "Kyoto")
            #expect(call.callID == "resp_g1_call_0")
        }
        #expect(events.contains(.usage(TokenUsage(inputTokens: 20, outputTokens: 20, reasoningTokens: 12, cachedInputTokens: 4))))
        #expect(events.last == .completed(responseID: "resp_g1", finishReason: .toolCalls))
    }

    @Test func blockedPromptIsContentFiltered() throws {
        var parser = GeminiResponseParser()
        #expect {
            _ = try parser.consume(["promptFeedback": ["blockReason": "SAFETY"]])
        } throws: { error in
            (error as? ChatError)?.kind == .contentFiltered
        }
    }

    @Test func emptyStreamFailsInsteadOfSucceedingSilently() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: ": keep-alive\n\n"))
        let transport = GeminiTransport(auth: ChatAuth.apiKey("k"), httpClient: client)
        await #expect(throws: ChatError.self) {
            _ = try await Self.collect(transport.send(ChatRequest(model: "m", items: [])))
        }
    }
}
