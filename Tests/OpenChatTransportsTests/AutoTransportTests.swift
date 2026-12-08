import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Auto wire format fallback")
struct AutoTransportTests {
    static let completionsBody = TransportTestSupport.sse([#"{"id":"c","choices":[{"index":0,"delta":{"content":"from completions"},"finish_reason":"stop"}]}"#], done: true)
    static let responsesBody = TransportTestSupport.sse([#"{"type":"response.output_text.delta","item_id":"m","delta":"from responses"}"#, #"{"type":"response.completed","response":{"id":"r"}}"#])

    private func client(responsesStatus: Int) -> MockHTTPClient {
        MockHTTPClient { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/responses") {
                return responsesStatus == 200
                    ? MockHTTPResponse(text: Self.responsesBody)
                    : MockHTTPResponse(status: responsesStatus, text: #"{"error":"nope"}"#)
            }
            return MockHTTPResponse(text: Self.completionsBody)
        }
    }

    private func paths(_ client: MockHTTPClient) -> [String] {
        client.requests.compactMap { $0.url?.lastPathComponent }
    }

    @Test(arguments: [404, 405])
    func fallsBackAndCachesOnUnsupportedEndpoint(status: Int) async throws {
        let cache = WireFormatCache()
        let client = client(responsesStatus: status)
        let transport = AutoTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("k"), httpClient: client, cache: cache)
        let request = ChatRequest(model: "m", items: [.message(MessageItem(role: .user, text: "hi"))], historyMode: .statefulPreviousResponseID, previousResponseID: "resp_old")

        let first = try await TransportTestSupport.collect(transport.send(request))
        #expect(TransportTestSupport.text(of: first) == "from completions")
        #expect(paths(client) == ["responses", "completions"])
        #expect(cache.resolvedFormat(for: TransportTestSupport.baseURL) == .chatCompletions)

        let second = try await TransportTestSupport.collect(transport.send(request))
        #expect(TransportTestSupport.text(of: second) == "from completions")
        #expect(paths(client) == ["responses", "completions", "completions"])

        // A new transport for the same base URL reuses the cached decision.
        let other = AutoTransport(baseURL: URL(string: "https://api.example.com/v1/")!, auth: ChatAuth.apiKey("k"), httpClient: client, cache: cache)
        _ = try await TransportTestSupport.collect(other.send(request))
        #expect(paths(client).last == "completions")
        #expect(paths(client).count == 4)
    }

    @Test(arguments: [401, 403, 429, 500, 502])
    func neverFallsBackOnOtherFailures(status: Int) async throws {
        let cache = WireFormatCache()
        let client = client(responsesStatus: status)
        let transport = AutoTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("k"), httpClient: client, cache: cache)
        do {
            _ = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.httpStatus == status)
        }
        #expect(paths(client) == ["responses"])
        #expect(cache.resolvedFormat(for: TransportTestSupport.baseURL) == nil)
    }

    @Test func successfulResponsesNeverTouchesCompletions() async throws {
        let cache = WireFormatCache()
        let client = client(responsesStatus: 200)
        let transport = AutoTransport(baseURL: TransportTestSupport.baseURL, auth: ChatAuth.apiKey("k"), httpClient: client, cache: cache)
        let events = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "m", items: [])))
        #expect(TransportTestSupport.text(of: events) == "from responses")
        #expect(paths(client) == ["responses"])
        #expect(cache.resolvedFormat(for: TransportTestSupport.baseURL) == nil)
    }

    @Test func cacheIsPerBaseURLAndResettable() {
        let cache = WireFormatCache()
        cache.record(.chatCompletions, for: URL(string: "https://a.example.com/v1")!)
        #expect(cache.resolvedFormat(for: URL(string: "https://a.example.com/v1/")!) == .chatCompletions)
        #expect(cache.resolvedFormat(for: URL(string: "https://b.example.com/v1")!) == nil)
        cache.reset()
        #expect(cache.resolvedFormat(for: URL(string: "https://a.example.com/v1")!) == nil)
    }

    @Test func endpointWithAutoFormatBuildsAutoTransport() {
        let endpoint = ChatEndpoint.proxy(baseURL: TransportTestSupport.baseURL, wireFormat: .auto, auth: .none, model: "m")
        #expect(endpoint.makeTransport() is AutoTransport)
    }
}
