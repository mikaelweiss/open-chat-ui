import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Open Responses background runs")
struct BackgroundRunTransportTests {
    private func transport(_ client: MockHTTPClient) -> OpenResponsesTransport {
        OpenResponsesTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("sk-test"), extraHeaders: ["X-Title": "Demo"], httpClient: client)
    }

    private func parse(_ payloads: [String], skippingThrough sequence: Int? = nil) throws -> [ChatStreamEvent] {
        var parser = OpenResponsesEventParser(skippingThrough: sequence)
        var events: [ChatStreamEvent] = []
        for payload in payloads {
            events += try parser.handle(SSEEvent(data: payload))
        }
        return events + parser.finish()
    }

    private func sequences(in events: [ChatStreamEvent]) -> [Int] {
        events.compactMap { if case .sequence(let value) = $0 { return value } else { return nil } }
    }

    private func results(in events: [ChatStreamEvent]) -> [ToolResultItem] {
        events.compactMap { if case .toolResult(let result) = $0 { return result } else { return nil } }
    }

    // MARK: - Request body

    @Test func backgroundForcesStoreAndDropsEncryptedReasoningInclude() {
        let request = ChatRequest(model: "m", items: [.message(MessageItem(role: .user, text: "Hi"))], store: false, background: true)
        let body = OpenResponsesTransport.requestBody(for: request)
        #expect(body["background"] == true)
        #expect(body["store"] == true)
        #expect(body["include"] == nil)
        #expect(body["stream"] == true)
    }

    @Test func foregroundRequestsOmitBackground() {
        let body = OpenResponsesTransport.requestBody(for: ChatRequest(model: "m", items: []))
        #expect(body["background"] == nil)
        #expect(body["store"] == false)
        #expect(body["include"] == ["reasoning.encrypted_content"])
    }

    @Test func serverToolOutputsAreNotSentBackAsFunctionOutputs() {
        let items: [ChatItem] = [
            .message(MessageItem(role: .user, text: "Search it")),
            .toolCall(ToolCallItem(id: "mcp_1", callID: "mcp_1", name: "lookup", argumentsJSON: "{}", origin: .mcp(serverID: "docs"))),
            .toolResult(ToolResultItem(callID: "mcp_1", name: "lookup", output: "server output")),
            .toolCall(ToolCallItem(id: "fc_1", callID: "call_1", name: "get_weather", argumentsJSON: "{}")),
            .toolResult(ToolResultItem(callID: "call_1", name: "get_weather", output: "client output"))
        ]
        let input = OpenResponsesTransport.inputItems(for: items)
        let outputs = input.filter { $0["type"] == "function_call_output" }
        #expect(outputs.map { $0["call_id"] } == ["call_1"])
        #expect(!input.contains { $0["call_id"] == "mcp_1" })

        // Chat Completions history stays valid too: no tool message without its call.
        let messages = ChatCompletionsTransport.messages(for: ChatRequest(model: "m", items: items))
        #expect(messages.filter { $0["role"] == "tool" }.map { $0["tool_call_id"] } == ["call_1"])
    }

    // MARK: - Resume and cancel

    @Test func resumeRequestsTheRunStreamAfterTheLastSequence() async throws {
        let body = TransportTestSupport.sse([
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":" world","sequence_number":8}"#,
            #"{"type":"response.completed","response":{"id":"resp_1","status":"completed"},"sequence_number":9}"#
        ])
        let client = MockHTTPClient(response: MockHTTPResponse(text: body))
        let events = try await TransportTestSupport.collect(transport(client).resume(runID: "resp_1", afterSequence: 7))

        let request = try #require(client.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://api.example.com/v1/responses/resp_1?stream=true&starting_after=7")
        #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(request.value(forHTTPHeaderField: "X-Title") == "Demo")
        #expect(request.httpBody == nil)
        #expect(TransportTestSupport.text(of: events) == " world")
        #expect(sequences(in: events) == [8, 9])
        #expect(TransportTestSupport.finishReason(in: events) == .stop)
    }

    @Test func resumeWithoutSequenceStartsFromTheBeginning() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: ""))
        _ = try await TransportTestSupport.collect(transport(client).resume(runID: "resp_1", afterSequence: nil))
        #expect(client.requests.first?.url?.absoluteString == "https://api.example.com/v1/responses/resp_1?stream=true")
    }

    @Test(arguments: ["../../admin", "resp_1/cancel", "resp?x=1&stream=false", "resp#frag", "a b/%2e%2e", "..", "résp"])
    func runIDsCannotEscapeTheirPathSegment(runID: String) async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: ""))
        let resumable = transport(client)
        _ = try await TransportTestSupport.collect(resumable.resume(runID: runID, afterSequence: 3))
        try await resumable.cancel(runID: runID)

        let resume = try #require(client.requests.first?.url)
        let components = try #require(URLComponents(url: resume, resolvingAgainstBaseURL: false))
        #expect(components.host == "api.example.com")
        #expect(components.fragment == nil)
        #expect(components.queryItems == [URLQueryItem(name: "stream", value: "true"), URLQueryItem(name: "starting_after", value: "3")])
        // One encoded segment after /v1/responses/, which decodes back to the exact ID.
        let path = components.percentEncodedPath
        #expect(path.hasPrefix("/v1/responses/"))
        let segment = String(path.dropFirst("/v1/responses/".count))
        #expect(!segment.contains("/"))
        #expect(segment.removingPercentEncoding == runID)

        let cancel = try #require(client.requests.last?.url)
        #expect(cancel.absoluteString == "https://api.example.com/v1/responses/\(segment)/cancel")
    }

    @Test func emptyRunIDFailsWithoutANetworkRequest() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: ""))
        await #expect(throws: ChatError.self) {
            try await transport(client).cancel(runID: "")
        }
        #expect(client.requests.isEmpty)
    }

    @Test func cancelPostsToTheCancelEndpoint() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: #"{"id":"resp_1","status":"cancelled"}"#))
        try await transport(client).cancel(runID: "resp_1")
        let request = try #require(client.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.example.com/v1/responses/resp_1/cancel")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
    }

    @Test func expiredRunReportsNotFound() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(status: 404, text: #"{"error":{"message":"No response found"}}"#))
        do {
            _ = try await TransportTestSupport.collect(transport(client).resume(runID: "resp_gone", afterSequence: 4))
            Issue.record("Expected a not-found error")
        } catch let error as ChatError {
            #expect(error.kind == .notFound)
        }
    }

    @Test func autoTransportRefusesBackgroundRunsAfterFallingBack() async throws {
        let cache = WireFormatCache()
        cache.record(.chatCompletions, for: TransportTestSupport.baseURL)
        let client = MockHTTPClient(response: MockHTTPResponse(text: ""))
        let auto = AutoTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("k"), httpClient: client, cache: cache)
        do {
            _ = try await TransportTestSupport.collect(auto.resume(runID: "resp_1", afterSequence: nil))
            Issue.record("Expected unsupportedEndpoint")
        } catch let error as ChatError {
            #expect(error.kind == .unsupportedEndpoint)
        }
        #expect(client.requests.isEmpty)
    }

    // MARK: - Parser

    @Test func sequenceNumbersFollowTheEventsTheyNumber() throws {
        let events = try parse([
            #"{"type":"response.created","response":{"id":"resp_1","model":"m"},"sequence_number":0}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"Hi","sequence_number":1}"#
        ])
        #expect(events.prefix(4) == [
            .responseStarted(responseID: "resp_1", model: "m"),
            .sequence(0),
            .textDelta(itemID: "msg_1", delta: "Hi"),
            .sequence(1)
        ])
    }

    @Test func replayedEventsAtOrBeforeTheResumePointAreSkipped() throws {
        let events = try parse([
            #"{"type":"response.created","response":{"id":"resp_1"},"sequence_number":0}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"Hello","sequence_number":1}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":" again","sequence_number":2}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":" there","sequence_number":3}"#
        ], skippingThrough: 2)
        #expect(TransportTestSupport.text(of: events) == " there")
        #expect(sequences(in: events) == [3])
    }

    @Test func queuedStartsTheResponse() throws {
        let events = try parse([#"{"type":"response.queued","response":{"id":"resp_q","status":"queued"},"sequence_number":0}"#])
        #expect(events.first == .responseStarted(responseID: "resp_q", model: nil))
    }

    @Test func cancelledFinishesWithCancelled() throws {
        let events = try parse([
            #"{"type":"response.in_progress","response":{"id":"resp_1"}}"#,
            #"{"type":"response.cancelled","response":{"id":"resp_1","status":"cancelled"}}"#
        ])
        #expect(TransportTestSupport.finishReason(in: events) == .cancelled)
        #expect(events.filter { if case .completed = $0 { return true } else { return false } }.count == 1)
    }

    @Test func serverSideToolCallsBecomeServerCallsWithResults() throws {
        let events = try parse([
            #"{"type":"response.output_item.done","item":{"type":"mcp_call","id":"mcp_1","server_label":"docs","name":"lookup","arguments":"{\"q\":\"swift\"}","output":"Found 3 pages","error":null,"status":"completed"}}"#,
            #"{"type":"response.output_item.done","item":{"type":"mcp_call","id":"mcp_2","server_label":"docs","name":"lookup","arguments":"{}","output":null,"error":"Timed out"}}"#,
            #"{"type":"response.output_item.done","item":{"type":"web_search_call","id":"ws_1","status":"completed","action":{"type":"search","query":"lisbon weather"}}}"#,
            #"{"type":"response.output_item.done","item":{"type":"code_interpreter_call","id":"ci_1","status":"completed","code":"print(2)","outputs":[{"type":"logs","logs":"2"}]}}"#,
            #"{"type":"response.output_item.done","item":{"type":"file_search_call","id":"fs_1","status":"completed","queries":["plan"],"results":[{"filename":"plan.md"}]}}"#,
            #"{"type":"response.output_item.done","item":{"type":"function_call_output","id":"fco_1","call_id":"call_9","output":"{\"ok\":true}"}}"#
        ])
        let calls = TransportTestSupport.completedCalls(in: events)
        #expect(calls.map(\.name) == ["lookup", "lookup", "web_search", "code_interpreter", "file_search"])
        #expect(calls[0].origin == .mcp(serverID: "docs"))
        #expect(calls[0].argumentsJSON == #"{"q":"swift"}"#)
        #expect(calls[2].origin == .server)
        #expect(calls[2].arguments?["query"] == "lisbon weather")
        #expect(calls.allSatisfy { $0.origin != .client && $0.approval == .notRequired })

        let results = results(in: events)
        #expect(results.map(\.callID) == ["mcp_1", "mcp_2", "ci_1", "fs_1", "call_9"])
        #expect(results[0].output == "Found 3 pages")
        #expect(results[0].isError == false)
        #expect(results[1].output == "Timed out")
        #expect(results[1].isError)
        #expect(results[4].output == #"{"ok":true}"#)
        // Server tools never make the client think it has calls to run.
        #expect(TransportTestSupport.finishReason(in: events) == .stop)
    }

    @Test func mcpApprovalRequestsArrivePending() throws {
        let events = try parse([
            #"{"type":"response.output_item.done","item":{"type":"mcp_approval_request","id":"apr_1","server_label":"crm","name":"delete_contact","arguments":"{\"id\":7}"}}"#
        ])
        let call = try #require(TransportTestSupport.completedCalls(in: events).first)
        #expect(call.callID == "apr_1")
        #expect(call.origin == .mcp(serverID: "crm"))
        #expect(call.approval == .pending)
    }

    @Test func malformedServerItemsAndSequencesNeverThrow() throws {
        let events = try parse([
            #"{"type":"response.output_item.done","item":{"type":"mcp_call"}}"#,
            #"{"type":"response.output_item.done","item":{"type":"function_call_output","output":5}}"#,
            #"{"type":"response.output_item.done","item":{"type":"code_interpreter_call","outputs":"not a list","status":42}}"#,
            #"{"type":"response.output_item.done","item":{"type":"web_search_call","action":null},"sequence_number":"seven"}"#,
            #"{"type":"response.output_text.delta","item_id":"m","delta":"ok","sequence_number":-1}"#,
            #"{"type":"response.cancelled"}"#
        ])
        #expect(TransportTestSupport.text(of: events) == "ok")
        #expect(TransportTestSupport.finishReason(in: events) == .cancelled)
    }
}
