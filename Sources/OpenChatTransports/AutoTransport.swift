import Foundation
import OpenChatModels

/// Remembers which base URLs have fallen back to Chat Completions.
public final class WireFormatCache: @unchecked Sendable {
    public static let shared = WireFormatCache()

    private let lock = NSLock()
    private var formats: [String: WireFormat] = [:]

    public init() {}

    public func resolvedFormat(for baseURL: URL) -> WireFormat? {
        lock.withLock { formats[Self.key(baseURL)] }
    }

    public func record(_ format: WireFormat, for baseURL: URL) {
        lock.withLock { formats[Self.key(baseURL)] = format }
    }

    public func reset() {
        lock.withLock { formats.removeAll() }
    }

    private static func key(_ url: URL) -> String {
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

/// `WireFormat.auto`: tries Open Responses once and falls back to Chat Completions only on HTTP 404 or 405.
///
/// Authentication, rate-limit, and server errors never trigger a fallback, because switching
/// formats would hide the real problem.
///
/// Background runs are an Open Responses feature, so `resume` and `cancel` fail with
/// `unsupportedEndpoint` once the base URL has fallen back to Chat Completions.
public struct AutoTransport: ResumableChatTransport {
    public let baseURL: URL
    private let responses: OpenResponsesTransport
    private let completions: ChatCompletionsTransport
    private let cache: WireFormatCache

    public init(endpoint: ChatEndpoint, httpClient: any HTTPClient = URLSessionHTTPClient(), cache: WireFormatCache = .shared) {
        self.init(baseURL: endpoint.baseURL, auth: endpoint.auth, extraHeaders: endpoint.extraHeaders, httpClient: httpClient, cache: cache)
    }

    public init(
        baseURL: URL,
        auth: any AuthProvider,
        extraHeaders: [String: String] = [:],
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        cache: WireFormatCache = .shared
    ) {
        self.baseURL = baseURL
        self.responses = OpenResponsesTransport(baseURL: baseURL, auth: auth, extraHeaders: extraHeaders, httpClient: httpClient)
        self.completions = ChatCompletionsTransport(baseURL: baseURL, auth: auth, extraHeaders: extraHeaders, httpClient: httpClient)
        self.cache = cache
    }

    static func shouldFallBack(_ error: any Error) -> Bool {
        guard let status = (error as? ChatError)?.httpStatus else { return false }
        return status == 404 || status == 405
    }

    public func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let responses = responses
        let completions = completions
        let cache = cache
        let baseURL = baseURL
        return .chatEvents { continuation in
            if cache.resolvedFormat(for: baseURL) == .chatCompletions {
                for try await event in completions.send(request) {
                    continuation.yield(event)
                }
                return
            }
            var yieldedAny = false
            do {
                for try await event in responses.send(request) {
                    yieldedAny = true
                    continuation.yield(event)
                }
            } catch where !yieldedAny && Self.shouldFallBack(error) {
                WireSupport.log.info("Open Responses unavailable at \(baseURL.absoluteString); falling back to Chat Completions")
                cache.record(.chatCompletions, for: baseURL)
                var fallbackRequest = request
                fallbackRequest.historyMode = .stateless
                fallbackRequest.previousResponseID = nil
                fallbackRequest.background = false
                for try await event in completions.send(fallbackRequest) {
                    continuation.yield(event)
                }
            }
        }
    }

    public func resume(runID: String, afterSequence: Int?) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        let baseURL = baseURL
        guard cache.resolvedFormat(for: baseURL) != .chatCompletions else {
            return .chatEvents { _ in
                throw ChatError(.unsupportedEndpoint, diagnostic: "Background runs need Open Responses; \(baseURL.absoluteString) fell back to Chat Completions")
            }
        }
        return responses.resume(runID: runID, afterSequence: afterSequence)
    }

    public func cancel(runID: String) async throws {
        guard cache.resolvedFormat(for: baseURL) != .chatCompletions else {
            throw ChatError(.unsupportedEndpoint, diagnostic: "Background runs need Open Responses; \(baseURL.absoluteString) fell back to Chat Completions")
        }
        try await responses.cancel(runID: runID)
    }
}
