import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels

/// A canned HTTP response, optionally split into chunks to exercise streaming parsers.
public struct MockHTTPResponse: Sendable {
    public var head: HTTPResponseHead
    public var chunks: [Data]

    public init(status: Int = 200, headers: [String: String] = [:], chunks: [Data]) {
        self.head = HTTPResponseHead(statusCode: status, headers: headers)
        self.chunks = chunks
    }

    public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
        self.init(status: status, headers: headers, chunks: body.isEmpty ? [] : [body])
    }

    public init(status: Int = 200, headers: [String: String] = [:], text: String) {
        self.init(status: status, headers: headers, body: Data(text.utf8))
    }

    public var body: Data {
        chunks.reduce(into: Data()) { $0.append($1) }
    }
}

/// Records every request and answers with a deterministic handler. Intended for tests and previews.
public final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    public typealias Handler = @Sendable (URLRequest) throws -> MockHTTPResponse

    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let handler: Handler

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Always answers with the same response.
    public convenience init(response: MockHTTPResponse) {
        self.init { _ in response }
    }

    public var requests: [URLRequest] {
        lock.withLock { recorded }
    }

    private func record(_ request: URLRequest) throws -> MockHTTPResponse {
        lock.withLock { recorded.append(request) }
        return try handler(request)
    }

    public func data(for request: URLRequest) async throws -> (HTTPResponseHead, Data) {
        let response = try record(request)
        return (response.head, response.body)
    }

    public func stream(for request: URLRequest) async throws -> (HTTPResponseHead, AsyncThrowingStream<Data, any Error>) {
        let response = try record(request)
        let chunks = response.chunks
        let stream = AsyncThrowingStream<Data, any Error> { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
        return (response.head, stream)
    }
}

extension URLRequest {
    /// Request body as JSON, for assertions in tests.
    public var jsonBody: JSONValue? {
        httpBody.flatMap(JSONValue.parse)
    }
}
