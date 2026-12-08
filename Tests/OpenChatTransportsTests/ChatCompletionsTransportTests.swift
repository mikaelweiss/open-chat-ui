import Foundation
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Chat Completions transport")
struct ChatCompletionsTransportTests {
    private func stream(_ payloads: [String], chunkSize: Int = 0) async throws -> [ChatStreamEvent] {
        let data = Data(TransportTestSupport.sse(payloads, done: true).utf8)
        let chunks = chunkSize > 0 ? TransportTestSupport.chunks(data, size: chunkSize) : [data]
        let transport = ChatCompletionsTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("k"), httpClient: MockHTTPClient(response: MockHTTPResponse(chunks: chunks)))
        return try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
    }

    private static func content(_ text: String) -> String {
        let encoded = JSONValue.string(text).jsonString()
        return #"{"id":"c1","model":"m","choices":[{"index":0,"delta":{"content":"# + encoded + "}}]}"
    }

    @Test func reasoningContentFieldBecomesReasoning() async throws {
        let events = try await stream([
            #"{"id":"c1","model":"m","choices":[{"index":0,"delta":{"role":"assistant","reasoning_content":"Think "}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"reasoning_content":"hard."}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"content":"Answer."}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#,
            #"{"id":"c1","choices":[],"usage":{"prompt_tokens":5,"completion_tokens":9,"completion_tokens_details":{"reasoning_tokens":4}}}"#
        ])
        #expect(events.first == .responseStarted(responseID: "c1", model: "m"))
        #expect(TransportTestSupport.reasoningText(of: events) == "Think hard.")
        #expect(TransportTestSupport.text(of: events) == "Answer.")
        let completed = events.compactMap { if case .reasoningCompleted(let item) = $0 { return item } else { return nil } }
        #expect(completed.count == 1)
        #expect(completed.first?.content == "Think hard.")
        #expect(events.contains(.usage(TokenUsage(inputTokens: 5, outputTokens: 9, reasoningTokens: 4))))
        #expect(events.last == .completed(responseID: "c1", finishReason: .stop))
    }

    @Test func reasoningFieldIsAlsoAccepted() async throws {
        let events = try await stream([
            #"{"id":"c1","choices":[{"index":0,"delta":{"reasoning":"Step one."}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"content":"Done"},"finish_reason":"stop"}]}"#
        ])
        #expect(TransportTestSupport.reasoningText(of: events) == "Step one.")
        #expect(TransportTestSupport.text(of: events) == "Done")
    }

    @Test func noReasoningMeansNoReasoningItem() async throws {
        let events = try await stream([Self.content("Plain answer")])
        #expect(!events.contains { if case .reasoningCompleted = $0 { return true } else { return false } })
    }

    @Test func thinkTagsSplitAcrossChunksAreSeparated() async throws {
        let events = try await stream([
            Self.content("<thi"),
            Self.content("nk>Let me"),
            Self.content(" think</th"),
            Self.content("ink>\n\nThe answer"),
            Self.content(" is 4 < 5.")
        ], chunkSize: 3)
        #expect(TransportTestSupport.reasoningText(of: events) == "Let me think")
        #expect(TransportTestSupport.text(of: events) == "The answer is 4 < 5.")
    }

    @Test func thinkSplitterIsIndependentOfSplitPosition() {
        let input = "Intro <think>step 1\nstep 2</think>\n\nFinal <b>answer</b> with <thinking> text"
        func run(_ pieces: [String]) -> (String, String) {
            var splitter = ThinkTagSplitter()
            var text = ""
            var reasoning = ""
            for segment in pieces.flatMap({ splitter.feed($0) }) + splitter.finish() {
                switch segment {
                case .text(let value): text += value
                case .reasoning(let value): reasoning += value
                }
            }
            return (text, reasoning)
        }
        let expected = run([input])
        #expect(expected.0 == "Intro Final <b>answer</b> with <thinking> text")
        #expect(expected.1 == "step 1\nstep 2")
        let characters = Array(input)
        for split in 0...characters.count {
            let result = run([String(characters[..<split]), String(characters[split...])])
            #expect(result == expected, "split at \(split)")
        }
        #expect(run(characters.map { String($0) }) == expected)
    }

    @Test func heldPartialTagIsFlushedAtEnd() {
        var splitter = ThinkTagSplitter()
        #expect(splitter.feed("a <") == [.text("a ")])
        #expect(splitter.finish() == [.text("<")])
    }

    @Test func toolCallsAccumulateByIndex() async throws {
        let events = try await stream([
            #"{"id":"c1","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"get_weather","arguments":""}}]}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"id":"call_b","type":"function","function":{"name":"get_time","arguments":"{\"tz\":"}}]}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"city\":"}}]}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"function":{"arguments":"\"UTC\"}"}}]}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"Paris\"}"}}]}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}"#
        ], chunkSize: 11)
        let calls = TransportTestSupport.completedCalls(in: events)
        #expect(calls.map(\.callID) == ["call_a", "call_b"])
        #expect(calls.map(\.name) == ["get_weather", "get_time"])
        #expect(calls.map(\.argumentsJSON) == [#"{"city":"Paris"}"#, #"{"tz":"UTC"}"#])
        #expect(events.contains(.toolCallStarted(itemID: "fc_call_a", callID: "call_a", name: "get_weather")))
        #expect(TransportTestSupport.finishReason(in: events) == .toolCalls)
    }

    @Test func toolCallWithoutFinishReasonCompletesAtEndOfStream() async throws {
        let events = try await stream([
            #"{"id":"c1","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"name":"ping"}}]}}]}"#
        ])
        let calls = TransportTestSupport.completedCalls(in: events)
        #expect(calls.count == 1)
        #expect(calls.first?.argumentsJSON == "{}")
        #expect(calls.first?.callID.isEmpty == false)
        #expect(TransportTestSupport.finishReason(in: events) == .toolCalls)
    }

    @Test func midStreamErrorThrowsPlainError() async throws {
        do {
            _ = try await stream([Self.content("Hi"), #"{"error":{"message":"Upstream overloaded at 10.0.0.1","code":"server_error"}}"#])
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == .serverUnavailable)
            #expect(!error.userMessage.contains("10.0.0.1"))
        }
    }

    @Test func requestBodyMapsHistory() throws {
        let image = ChatAttachment(kind: .image, filename: "a.jpg", mimeType: "image/jpeg", url: URL(string: "https://example.com/a.jpg"))
        let items: [ChatItem] = [
            .message(MessageItem(role: .user, text: "Weather?")),
            .reasoning(ReasoningItem(summary: ["hidden"], encryptedContent: "x")),
            .message(MessageItem(role: .assistant, text: "Checking.")),
            .toolCall(ToolCallItem(callID: "c1", name: "get_weather", argumentsJSON: "{}")),
            .toolCall(ToolCallItem(callID: "c2", name: "get_time", argumentsJSON: "{}")),
            .toolResult(ToolResultItem(callID: "c1", name: "get_weather", output: "sunny")),
            .toolResult(ToolResultItem(callID: "c2", name: "get_time", output: "noon")),
            .message(MessageItem(role: .assistant, text: "")),
            .message(MessageItem(role: .user, parts: [.text("And this?"), .image(image)])),
            .toolCall(ToolCallItem(callID: "c3", name: "lookup", argumentsJSON: "{}"))
        ]
        let request = ChatRequest(
            model: "m",
            items: items,
            instructions: "System prompt",
            tools: [ChatToolDefinition(name: "get_weather", description: "Weather")],
            toolChoice: .function(name: "get_weather"),
            reasoningEffort: .low,
            maxOutputTokens: 256
        )
        let body = ChatCompletionsTransport.requestBody(for: request)
        #expect(body["reasoning_effort"] == "low")
        #expect(body["stream_options"] == ["include_usage": true])
        #expect(body["max_tokens"] == 256)
        #expect(body["tool_choice"] == ["type": "function", "function": ["name": "get_weather"]])
        #expect(body["tools"]?[0]?["function"]?["name"] == "get_weather")

        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages.map { $0["role"]?.stringValue } == ["system", "user", "assistant", "tool", "tool", "user", "assistant"])
        #expect(messages[1]["content"] == "Weather?")
        #expect(messages[2]["content"] == "Checking.")
        #expect(messages[2]["tool_calls"]?.arrayValue?.compactMap { $0["id"]?.stringValue } == ["c1", "c2"])
        #expect(messages[3] == ["role": "tool", "tool_call_id": "c1", "content": "sunny"])
        #expect(messages[5]["content"]?[1] == ["type": "image_url", "image_url": ["url": "https://example.com/a.jpg"]])
        #expect(messages[6]["content"] == .null)
        #expect(messages[6]["tool_calls"]?[0]?["function"]?["name"] == "lookup")
    }

    @Test func postsToChatCompletionsPath() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: TransportTestSupport.sse([Self.content("x")], done: true)))
        let transport = ChatCompletionsTransport(baseURL: URL(string: "https://api.example.com/v1/")!, auth: ChatAuth.apiKey("k"), httpClient: client)
        _ = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
        #expect(client.requests.first?.url?.absoluteString == "https://api.example.com/v1/chat/completions")
    }
}
