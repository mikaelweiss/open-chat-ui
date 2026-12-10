import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
import OpenChatTransports
import OpenChatProviders

@Suite("AnthropicMessagesTransport")
struct AnthropicMessagesTransportTests {
    static let recordedStream = """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_01","type":"message","role":"assistant","model":"claude-test","content":[],"usage":{"input_tokens":42,"cache_read_input_tokens":10,"output_tokens":1}}}

    event: ping
    data: {"type":"ping"}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"The user wants the weather. "}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"I should call the tool."}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig-abc"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":0}

    event: content_block_start
    data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Checking the weather in Zürich "}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"for you."}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":1}

    event: content_block_start
    data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_01","name":"get_weather","input":{}}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"city\\": \\"Zü"}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"rich\\"}"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":2}

    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":87}}

    event: message_stop
    data: {"type":"message_stop"}

    """

    static func transport(_ client: MockHTTPClient) -> AnthropicMessagesTransport {
        AnthropicMessagesTransport(auth: ChatAuth.apiKey("sk-ant-test"), httpClient: client)
    }

    static func collect(_ stream: AsyncThrowingStream<ChatStreamEvent, any Error>) async throws -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    /// Projection without timestamps so runs can be compared.
    static func describe(_ events: [ChatStreamEvent]) -> [String] {
        events.map { event in
            switch event {
            case .reasoningCompleted(let item):
                return "reasoningCompleted(\(item.id), \(item.content), \(item.encryptedContent ?? "nil"))"
            default:
                return String(describing: event)
            }
        }
    }

    // MARK: - Request encoding

    @Test func requestBodyMapsHistoryAndMergesConsecutiveRoles() throws {
        let image = ChatAttachment(kind: .image, filename: "a.png", mimeType: "image/png", data: Data([1, 2, 3]))
        let request = ChatRequest(
            model: "claude-test",
            items: [
                .message(MessageItem(role: .system, text: "Be brief.")),
                .message(MessageItem(role: .user, parts: [.text("What is in this picture?"), .image(image)])),
                .message(MessageItem(role: .user, text: "And the weather?")),
                .reasoning(ReasoningItem(content: "Need the tool.", encryptedContent: "sig-1")),
                .reasoning(ReasoningItem(content: "Unsigned reasoning must not be replayed.")),
                .message(MessageItem(role: .assistant, text: "Let me check.")),
                .toolCall(ToolCallItem(callID: "toolu_1", name: "get_weather", argumentsJSON: #"{"city":"Oslo"}"#)),
                .toolResult(ToolResultItem(callID: "toolu_1", name: "get_weather", output: #"{"temp":3}"#)),
                .message(MessageItem(role: .user, text: "Thanks"))
            ],
            instructions: "You are helpful.",
            tools: [ChatToolDefinition(name: "get_weather", description: "Weather", parameters: .object(properties: ["city": .string()], required: ["city"]))]
        )
        let body = AnthropicMessagesTransport.requestBody(for: request, maxTokens: 1_000)

        #expect(body["system"]?.stringValue == "You are helpful.\n\nBe brief.")
        #expect(body["stream"]?.boolValue == true)
        #expect(body["max_tokens"]?.intValue == 1_000)
        #expect(body["thinking"] == nil)

        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages.map { $0["role"]?.stringValue } == ["user", "assistant", "user"])

        let firstUser = try #require(messages[0]["content"]?.arrayValue)
        #expect(firstUser.map { $0["type"]?.stringValue } == ["text", "image", "text"])
        #expect(firstUser[1]["source"]?["media_type"]?.stringValue == "image/png")
        #expect(firstUser[1]["source"]?["data"]?.stringValue == Data([1, 2, 3]).base64EncodedString())

        let assistant = try #require(messages[1]["content"]?.arrayValue)
        #expect(assistant.map { $0["type"]?.stringValue } == ["thinking", "text", "tool_use"])
        #expect(assistant[0]["signature"]?.stringValue == "sig-1")
        #expect(assistant[0]["thinking"]?.stringValue == "Need the tool.")
        #expect(assistant[2]["id"]?.stringValue == "toolu_1")
        #expect(assistant[2]["input"]?["city"]?.stringValue == "Oslo")

        let lastUser = try #require(messages[2]["content"]?.arrayValue)
        #expect(lastUser.map { $0["type"]?.stringValue } == ["tool_result", "text"])
        #expect(lastUser[0]["tool_use_id"]?.stringValue == "toolu_1")
        #expect(lastUser[0]["is_error"] == nil)

        let tool = try #require(body["tools"]?[0])
        #expect(tool["name"]?.stringValue == "get_weather")
        #expect(tool["input_schema"]?["required"] == ["city"])
        #expect(body["tool_choice"]?["type"]?.stringValue == "auto")
    }

    @Test func malformedToolArgumentsBecomeEmptyInputObject() throws {
        let request = ChatRequest(model: "m", items: [
            .message(MessageItem(role: .user, text: "Hi")),
            .toolCall(ToolCallItem(callID: "t1", name: "x", argumentsJSON: "{not json")),
            .toolResult(ToolResultItem(callID: "t1", name: "x", output: "failed", isError: true))
        ])
        let body = AnthropicMessagesTransport.requestBody(for: request, maxTokens: 100)
        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages[1]["content"]?[0]?["input"] == .object([:]))
        #expect(messages[2]["content"]?[0]?["is_error"]?.boolValue == true)
    }

    @Test func thinkingBudgetRaisesMaxTokensAndDropsTemperature() {
        let request = ChatRequest(model: "m", items: [.message(MessageItem(role: .user, text: "Hi"))], reasoningEffort: .high, temperature: 0.7)
        let body = AnthropicMessagesTransport.requestBody(for: request, maxTokens: 8_192, thinkingControl: .budgetTokens)
        #expect(body["thinking"]?["type"]?.stringValue == "enabled")
        #expect(body["thinking"]?["budget_tokens"]?.intValue == 24_576)
        let maxTokens = body["max_tokens"]?.intValue ?? 0
        #expect(maxTokens > 24_576)
        #expect(body["temperature"] == nil)

        let off = ChatRequest(model: "m", items: [], reasoningEffort: ReasoningEffort.none, temperature: 0.7)
        let offBody = AnthropicMessagesTransport.requestBody(for: off, maxTokens: 512, thinkingControl: .budgetTokens)
        #expect(offBody["thinking"] == nil)
        #expect(offBody["temperature"]?.doubleValue == 0.7)
    }

    @Test("Effort goes in output_config, Minimal becomes low, and Off disables thinking", arguments: [
        (ReasoningEffort.minimal, "low"), (.low, "low"), (.medium, "medium"), (.high, "high"), (.xhigh, "xhigh"), (.max, "max")
    ])
    func effortParameter(effort: ReasoningEffort, expected: String) {
        let request = ChatRequest(model: "m", items: [.message(MessageItem(role: .user, text: "Hi"))], reasoningEffort: effort, temperature: 0.7)
        let body = AnthropicMessagesTransport.requestBody(for: request, maxTokens: 8_192)
        #expect(body["output_config"]?["effort"]?.stringValue == expected)
        #expect(body["thinking"] == nil)
        #expect(body["temperature"] == nil)
        #expect(body["max_tokens"]?.intValue == 8_192)
    }

    @Test func effortOffDisablesThinkingAndUnsetLeavesDefaults() {
        let off = AnthropicMessagesTransport.requestBody(for: ChatRequest(model: "m", items: [], reasoningEffort: ReasoningEffort.none, temperature: 0.7), maxTokens: 512)
        #expect(off["output_config"] == nil)
        #expect(off["thinking"]?["type"]?.stringValue == "disabled")
        #expect(off["temperature"]?.doubleValue == 0.7)

        let unset = AnthropicMessagesTransport.requestBody(for: ChatRequest(model: "m", items: []), maxTokens: 512)
        #expect(unset["output_config"] == nil)
        #expect(unset["thinking"] == nil)
    }

    @Test func sendsAuthAndVersionHeadersToMessagesEndpoint() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: Self.recordedStream))
        _ = try await Self.collect(Self.transport(client).send(ChatRequest(model: "claude-test", items: [.message(MessageItem(role: .user, text: "Hi"))])))
        let sent = try #require(client.requests.first)
        #expect(sent.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
        #expect(sent.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.jsonBody?["model"]?.stringValue == "claude-test")
    }

    // MARK: - Stream parsing

    @Test func parsesThinkingTextAndSplitToolUse() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: Self.recordedStream))
        let events = try await Self.collect(Self.transport(client).send(ChatRequest(model: "m", items: [])))

        #expect(events.first == .responseStarted(responseID: "msg_01", model: "claude-test"))

        let reasoning = events.compactMap { event -> ReasoningItem? in
            if case .reasoningCompleted(let item) = event { return item }
            return nil
        }
        #expect(reasoning.count == 1)
        #expect(reasoning.first?.content == "The user wants the weather. I should call the tool.")
        #expect(reasoning.first?.encryptedContent == "sig-abc")

        let text = events.compactMap { event -> String? in
            if case .textDelta(_, let delta) = event { return delta }
            return nil
        }.joined()
        #expect(text == "Checking the weather in Zürich for you.")

        #expect(events.contains(.toolCallStarted(itemID: "toolu_01", callID: "toolu_01", name: "get_weather")))
        let call = events.compactMap { event -> ToolCallItem? in
            if case .toolCallCompleted(let item) = event { return item }
            return nil
        }.first
        #expect(call?.callID == "toolu_01")
        #expect(call?.arguments?["city"]?.stringValue == "Zürich")

        #expect(events.contains(.usage(TokenUsage(inputTokens: 42, outputTokens: 87, cachedInputTokens: 10))))
        #expect(events.last == .completed(responseID: "msg_01", finishReason: .toolCalls))
    }

    @Test(arguments: [1, 2, 3, 7, 64])
    func chunkBoundariesDoNotChangeEvents(chunkSize: Int) async throws {
        let whole = Data(Self.recordedStream.utf8)
        let baseline = try await Self.collect(Self.transport(MockHTTPClient(response: MockHTTPResponse(body: whole))).send(ChatRequest(model: "m", items: [])))

        var chunks: [Data] = []
        var index = whole.startIndex
        while index < whole.endIndex {
            let end = whole.index(index, offsetBy: chunkSize, limitedBy: whole.endIndex) ?? whole.endIndex
            chunks.append(whole[index..<end])
            index = end
        }
        let split = try await Self.collect(Self.transport(MockHTTPClient(response: MockHTTPResponse(chunks: chunks))).send(ChatRequest(model: "m", items: [])))
        #expect(Self.describe(split) == Self.describe(baseline))
    }

    @Test func errorEventMapsToPlainLanguageError() async throws {
        let stream = """
        event: message_start
        data: {"type":"message_start","message":{"id":"msg_02","model":"m","usage":{"input_tokens":1}}}

        event: error
        data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}

        """
        let client = MockHTTPClient(response: MockHTTPResponse(text: stream))
        do {
            _ = try await Self.collect(Self.transport(client).send(ChatRequest(model: "m", items: [])))
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == .serverUnavailable)
            #expect(error.diagnosticMessage.contains("overloaded_error"))
            #expect(!error.userMessage.contains("overloaded"))
        }
    }

    @Test func httpFailureMapsToChatError() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(status: 401, text: #"{"type":"error","error":{"type":"authentication_error"}}"#))
        do {
            _ = try await Self.collect(Self.transport(client).send(ChatRequest(model: "m", items: [])))
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == .unauthorized)
            #expect(error.httpStatus == 401)
        }
    }

    @Test func truncatedStreamFailsInsteadOfSucceedingSilently() async throws {
        let truncated = String(Self.recordedStream.prefix(while: { $0 != "4" }))
        let client = MockHTTPClient(response: MockHTTPResponse(text: truncated))
        await #expect(throws: ChatError.self) {
            _ = try await Self.collect(Self.transport(client).send(ChatRequest(model: "m", items: [])))
        }
    }

    @Test func malformedAndUnknownEventsAreIgnored() throws {
        var parser = AnthropicStreamParser()
        let hostile = [
            SSEEvent(data: "{not json"),
            SSEEvent(data: "[]"),
            SSEEvent(data: #"{"type":"content_block_delta","index":99,"delta":{"type":"text_delta","text":"orphan"}}"#),
            SSEEvent(data: #"{"type":"content_block_start","index":"zero"}"#),
            SSEEvent(data: #"{"type":"content_block_stop","index":5}"#),
            SSEEvent(data: #"{"type":"something_new"}"#)
        ]
        for event in hostile {
            #expect(try parser.consume(event).isEmpty)
        }
    }

    @Test func emptyToolInputCompletesWithEmptyObject() throws {
        var parser = AnthropicStreamParser()
        _ = try parser.consume(SSEEvent(data: #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_9","name":"now","input":{}}}"#))
        let events = try parser.consume(SSEEvent(data: #"{"type":"content_block_stop","index":0}"#))
        #expect(events == [.toolCallCompleted(ToolCallItem(id: "toolu_9", callID: "toolu_9", name: "now", argumentsJSON: "{}"))])
    }
}
