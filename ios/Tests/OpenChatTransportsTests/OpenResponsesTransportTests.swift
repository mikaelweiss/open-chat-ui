import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Open Responses transport")
struct OpenResponsesTransportTests {
    static let image = ChatAttachment(kind: .image, filename: "photo.png", mimeType: "image/png", data: Data([1, 2, 3]))
    static let pdf = ChatAttachment(kind: .file, filename: "notes.pdf", mimeType: "application/pdf", data: Data([4, 5]))

    static var history: [ChatItem] {
        [
            .message(MessageItem(id: "u1", role: .user, parts: [.text("What's in these?"), .image(image), .file(pdf)])),
            .reasoning(ReasoningItem(id: "rs_1", summary: ["Looking at both files."], encryptedContent: "gAAAA-opaque==")),
            .reasoning(ReasoningItem(id: "rs_plain", summary: ["No blob, so not sent."])),
            .message(MessageItem(id: "a1", role: .assistant, text: "Let me check the weather too.")),
            .toolCall(ToolCallItem(id: "fc_1", callID: "call_1", name: "get_weather", argumentsJSON: #"{"city":"Lisbon"}"#)),
            .toolCall(ToolCallItem(id: "ws_1", callID: "ws_1", name: "web_search", argumentsJSON: "{}", origin: .server)),
            .toolResult(ToolResultItem(callID: "call_1", name: "get_weather", output: #"{"temp":18}"#)),
            .artifact(ArtifactItem(kind: .file, title: "x", mimeType: "text/plain", storage: .inline("x")))
        ]
    }

    static let weatherTool = ChatToolDefinition(
        name: "get_weather",
        description: "Get the weather for a city.",
        parameters: .object(properties: ["city": .string(description: "City name")], required: ["city"])
    )

    @Test func statelessBodyPreservesEncryptedReasoningAndMapsItems() throws {
        let request = ChatRequest(model: "gpt-test", items: Self.history, instructions: "Be brief.", tools: [Self.weatherTool], reasoningEffort: .high)
        let body = OpenResponsesTransport.requestBody(for: request)

        #expect(body["model"] == "gpt-test")
        #expect(body["stream"] == true)
        #expect(body["store"] == false)
        #expect(body["instructions"] == "Be brief.")
        #expect(body["include"] == ["reasoning.encrypted_content"])
        #expect(body["previous_response_id"] == nil)
        #expect(body["reasoning"] == ["effort": "high", "summary": "auto"])
        #expect(body["tool_choice"] == "auto")

        let tool = try #require(body["tools"]?[0])
        #expect(tool["type"] == "function")
        #expect(tool["name"] == "get_weather")
        #expect(tool["parameters"]?["required"] == ["city"])

        let input = try #require(body["input"]?.arrayValue)
        #expect(input.map { $0["type"]?.stringValue } == ["message", "reasoning", "message", "function_call", "function_call_output"])

        let content = try #require(input[0]["content"]?.arrayValue)
        #expect(content[0] == ["type": "input_text", "text": "What's in these?"])
        #expect(content[1] == ["type": "input_image", "image_url": "data:image/png;base64,AQID"])
        #expect(content[2] == ["type": "input_file", "filename": "notes.pdf", "file_data": "data:application/pdf;base64,BAU="])

        #expect(input[1]["encrypted_content"] == "gAAAA-opaque==")
        #expect(input[1]["id"] == "rs_1")
        #expect(input[1]["summary"]?[0]?["text"] == "Looking at both files.")

        #expect(input[2]["role"] == "assistant")
        #expect(input[2]["content"]?[0]?["type"] == "output_text")
        #expect(input[3] == ["type": "function_call", "call_id": "call_1", "name": "get_weather", "arguments": #"{"city":"Lisbon"}"#])
        #expect(input[4] == ["type": "function_call_output", "call_id": "call_1", "output": #"{"temp":18}"#])
    }

    @Test func statefulBodyUsesPreviousResponseIDWithoutInclude() {
        let request = ChatRequest(
            model: "m",
            items: [.message(MessageItem(role: .user, text: "Next"))],
            historyMode: .statefulPreviousResponseID,
            previousResponseID: "resp_123",
            store: true
        )
        let body = OpenResponsesTransport.requestBody(for: request)
        #expect(body["previous_response_id"] == "resp_123")
        #expect(body["include"] == nil)
        #expect(body["store"] == true)
        #expect(body["tools"] == nil)
        #expect(body["reasoning"] == nil)
    }

    @Test func reasoningEffortNoneOmitsSummary() {
        let body = OpenResponsesTransport.requestBody(for: ChatRequest(model: "m", items: [], reasoningEffort: ReasoningEffort.none))
        #expect(body["reasoning"] == ["effort": "none"])
    }

    @Test("Every effort level goes out under its API name", arguments: [
        (ReasoningEffort.minimal, "minimal"), (.xhigh, "xhigh"), (.max, "max")
    ])
    func effortNames(effort: ReasoningEffort, expected: String) {
        let responses = OpenResponsesTransport.requestBody(for: ChatRequest(model: "m", items: [], reasoningEffort: effort))
        #expect(responses["reasoning"]?["effort"]?.stringValue == expected)
        let completions = ChatCompletionsTransport.requestBody(for: ChatRequest(model: "m", items: [], reasoningEffort: effort))
        #expect(completions["reasoning_effort"]?.stringValue == expected)
    }

    static let fixture: String = TransportTestSupport.sse([
        #"{"type":"response.created","response":{"id":"resp_1","model":"gpt-test","status":"in_progress"}}"#,
        #"{"type":"response.in_progress","response":{"id":"resp_1"}}"#,
        #"{"type":"response.output_item.added","item":{"type":"reasoning","id":"rs_1"}}"#,
        #"{"type":"response.reasoning_summary_text.delta","item_id":"rs_1","delta":"Checking "}"#,
        #"{"type":"response.reasoning_summary_text.delta","item_id":"rs_1","delta":"the forecast."}"#,
        #"{"type":"response.output_item.done","item":{"type":"reasoning","id":"rs_1","summary":[{"type":"summary_text","text":"Checking the forecast."}],"encrypted_content":"enc=="}}"#,
        "{not json",
        #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"Sunny in "}"#,
        #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"Lisbon 🌞."}"#,
        #"{"type":"response.output_text.annotation.added","item_id":"msg_1","annotation":{"type":"url_citation","url":"https://example.com/w","title":"Forecast","start_index":0,"end_index":5}}"#,
        #"{"type":"response.output_item.added","item":{"type":"function_call","id":"fc_1","call_id":"call_9","name":"get_weather","arguments":""}}"#,
        #"{"type":"response.function_call_arguments.delta","item_id":"fc_1","delta":"{\"city\":"}"#,
        #"{"type":"response.function_call_arguments.delta","item_id":"fc_1","delta":"\"Porto\"}"}"#,
        #"{"type":"response.output_item.done","item":{"type":"function_call","id":"fc_1","call_id":"call_9","name":"get_weather","arguments":"{\"city\":\"Porto\"}"}}"#,
        #"{"type":"response.some_future_event","foo":1}"#,
        #"{"type":"response.completed","response":{"id":"resp_1","status":"completed","usage":{"input_tokens":12,"output_tokens":30,"input_tokens_details":{"cached_tokens":4},"output_tokens_details":{"reasoning_tokens":20}}}}"#
    ], eventNames: true)

    @Test(arguments: [1, 5, 64, 100_000])
    func parsesRecordedStreamRegardlessOfChunking(chunkSize: Int) async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(chunks: TransportTestSupport.chunks(Data(Self.fixture.utf8), size: chunkSize)))
        let transport = OpenResponsesTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("sk-test"), extraHeaders: ["X-Title": "Demo"], httpClient: client)
        let events = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "gpt-test", items: [])))

        #expect(events.first == .responseStarted(responseID: "resp_1", model: "gpt-test"))
        #expect(TransportTestSupport.reasoningText(of: events) == "Checking the forecast.")
        #expect(TransportTestSupport.text(of: events) == "Sunny in Lisbon 🌞.")

        let reasoning = events.compactMap { if case .reasoningCompleted(let item) = $0 { return item } else { return nil } }
        #expect(reasoning.first?.encryptedContent == "enc==")
        #expect(reasoning.first?.summary == ["Checking the forecast."])

        let citation = events.compactMap { if case .citation(_, let value) = $0 { return value } else { return nil } }.first
        #expect(citation?.url?.absoluteString == "https://example.com/w")
        #expect(citation?.endIndex == 5)

        #expect(events.contains(.toolCallStarted(itemID: "fc_1", callID: "call_9", name: "get_weather")))
        let calls = TransportTestSupport.completedCalls(in: events)
        #expect(calls.count == 1)
        #expect(calls.first?.argumentsJSON == #"{"city":"Porto"}"#)
        #expect(calls.first?.callID == "call_9")

        #expect(events.contains(.usage(TokenUsage(inputTokens: 12, outputTokens: 30, reasoningTokens: 20, cachedInputTokens: 4))))
        #expect(events.last == .completed(responseID: "resp_1", finishReason: .toolCalls))

        let request = try #require(client.requests.first)
        #expect(request.url?.absoluteString == "https://api.example.com/v1/responses")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
        #expect(request.value(forHTTPHeaderField: "X-Title") == "Demo")
        #expect(request.jsonBody?["model"] == "gpt-test")
    }

    /// A reasoning item as OpenRouter returns it for a model that signs its reasoning: readable text,
    /// a `signature` the standard doesn't name, and no `encrypted_content`.
    static let signedReasoningItem = #"{"id":"rs_tmp_1","type":"reasoning","status":"completed","content":[{"type":"reasoning_text","text":"Shortest verse first."}],"summary":[],"signature":"CAQSvQ=="}"#

    @Test func reasoningItemsGoBackExactlyAsReceived() throws {
        var parser = OpenResponsesEventParser()
        let events = try parser.handle(SSEEvent(data: #"{"type":"response.output_item.done","item":"# + Self.signedReasoningItem + "}"))
        let reasoning = try #require(events.compactMap { if case .reasoningCompleted(let item) = $0 { return item } else { return nil } }.first)
        #expect(reasoning.content == "Shortest verse first.")
        #expect(reasoning.encryptedContent == nil)

        let body = OpenResponsesTransport.requestBody(for: ChatRequest(model: "m", items: [.reasoning(reasoning)]))
        let sent = try #require(body["input"]?.arrayValue?.first)
        #expect(sent == JSONValue.parse(Self.signedReasoningItem))
    }

    @Test func reasoningWithoutAnythingToReplayIsLeftOut() {
        let body = OpenResponsesTransport.requestBody(for: ChatRequest(model: "m", items: [.reasoning(ReasoningItem(id: "r", content: "Local only."))]))
        #expect(body["input"]?.arrayValue?.isEmpty == true)
    }

    @Test func incompleteResponseReportsLength() throws {
        var parser = OpenResponsesEventParser()
        let events = try parser.handle(SSEEvent(data: #"{"type":"response.incomplete","response":{"id":"r","incomplete_details":{"reason":"max_output_tokens"}}}"#))
        #expect(events.last == .completed(responseID: "r", finishReason: .length))
        #expect(parser.finish().isEmpty)
    }

    @Test func streamWithoutTerminalEventStillCompletes() throws {
        var parser = OpenResponsesEventParser()
        _ = try parser.handle(SSEEvent(data: #"{"type":"response.output_text.delta","item_id":"m","delta":"hi"}"#))
        #expect(parser.finish() == [.completed(responseID: nil, finishReason: .stop)])
    }

    @Test func failedEventThrowsPlainLanguageError() async throws {
        let body = TransportTestSupport.sse([
            #"{"type":"response.created","response":{"id":"r"}}"#,
            #"{"type":"response.failed","response":{"id":"r","error":{"code":"rate_limit_exceeded","message":"Rate limit reached for org-abc on https://api.example.com"}}}"#
        ])
        let transport = OpenResponsesTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.none, httpClient: MockHTTPClient(response: MockHTTPResponse(text: body)))
        do {
            _ = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == .rateLimited)
            #expect(!error.userMessage.contains("org-abc"))
            #expect(!error.userMessage.contains("https://"))
            #expect(error.diagnosticMessage.contains("org-abc"))
        }
    }

    @Test(arguments: [(401, ChatError.Kind.unauthorized), (403, .forbidden), (429, .rateLimited), (500, .serverUnavailable), (503, .serverUnavailable)])
    func httpErrorsMapToPlainLanguage(status: Int, kind: ChatError.Kind) async throws {
        let response = MockHTTPResponse(status: status, headers: ["Retry-After": "7"], text: #"{"error":{"message":"Incorrect API key provided: sk-abc. See https://example.com"}}"#)
        let transport = OpenResponsesTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("k"), httpClient: MockHTTPClient(response: response))
        do {
            _ = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == kind)
            #expect(error.httpStatus == status)
            #expect(error.retryAfter == 7)
            #expect(!error.userMessage.contains(String(status)))
            #expect(!error.userMessage.contains("sk-abc"))
            #expect(!error.userMessage.contains("http"))
        }
    }

    @Test func missingCredentialFailsBeforeNetwork() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: ""))
        let transport = OpenResponsesTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("  "), httpClient: client)
        await #expect(throws: ChatError(.notConfigured, diagnostic: "Empty credential")) {
            _ = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
        }
        #expect(client.requests.isEmpty)
    }
}
