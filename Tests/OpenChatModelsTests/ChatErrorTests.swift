import Foundation
import Testing
@testable import OpenChatModels

@Suite("ChatError plain-language guarantees")
struct ChatErrorTests {
    private let hostileBody = #"{"error":{"message":"Invalid key sk-live-123 for https://api.example.com/v1/responses","code":"invalid_api_key"}}"#

    @Test(arguments: [400, 401, 402, 403, 404, 405, 408, 413, 422, 429, 500, 502, 503, 504, 418])
    func userMessageNeverLeaksStatusURLOrPayload(status: Int) {
        let error = ChatError.http(status: status, body: hostileBody)
        let message = error.userMessage
        #expect(!message.contains(String(status)))
        #expect(!message.contains("http"))
        #expect(!message.contains("{"))
        #expect(!message.contains("sk-live"))
        #expect(!message.contains("invalid_api_key"))
        #expect(!message.isEmpty)
        // Technical detail is kept for OSLog.
        #expect(error.diagnosticMessage.contains(String(status)))
        #expect(error.httpStatus == status)
    }

    @Test func everyKindHasPlainSentenceCopy() {
        for kind in ChatError.Kind.allCases {
            let message = ChatError(kind, diagnostic: "Swift.DecodingError.keyNotFound at /v1/x").userMessage
            #expect(message.first?.isUppercase == true, "\(kind) copy should start with a capital letter")
            #expect(message.hasSuffix("."), "\(kind) copy should be a full sentence")
            #expect(!message.contains("Error"), "\(kind) copy should not read like a stack trace")
            #expect(!message.contains("/"), "\(kind) copy should not contain paths or URLs")
            #expect(message.rangeOfCharacter(from: .decimalDigits) == nil, "\(kind) copy should not contain codes")
        }
    }

    @Test func httpStatusesMapToExpectedKinds() {
        #expect(ChatError.http(status: 401).kind == .unauthorized)
        #expect(ChatError.http(status: 403).kind == .forbidden)
        #expect(ChatError.http(status: 404).kind == .notFound)
        #expect(ChatError.http(status: 405).kind == .unsupportedEndpoint)
        #expect(ChatError.http(status: 429, retryAfter: 5).retryAfter == 5)
        #expect(ChatError.http(status: 429).kind == .rateLimited)
        #expect(ChatError.http(status: 503).kind == .serverUnavailable)
        #expect(ChatError.http(status: 400, body: "This model's maximum context length is 8192 tokens").kind == .contextTooLong)
        #expect(ChatError.http(status: 400, body: "bad field").kind == .invalidRequest)
    }

    @Test func diagnosticBodyIsTruncated() {
        let error = ChatError.http(status: 500, body: String(repeating: "x", count: 50_000))
        #expect(error.diagnosticMessage.count < 2_100)
    }

    @Test func wrapPreservesChatErrorAndClassifiesOthers() {
        let original = ChatError(.rateLimited, diagnostic: "slow down")
        #expect(ChatError.wrap(original) == original)
        #expect(ChatError.wrap(CancellationError()).kind == .cancelled)
        #expect(ChatError.wrap(URLError(.notConnectedToInternet)).kind == .offline)
        #expect(ChatError.wrap(URLError(.timedOut)).kind == .timeout)
        #expect(ChatError.wrap(URLError(.badServerResponse)).kind == .network)
        struct Custom: Error {}
        let wrapped = ChatError.wrap(Custom())
        #expect(wrapped.kind == .unknown)
        #expect(wrapped.userMessage == ChatError(.unknown).userMessage)
    }

    @Test func localizedDescriptionIsTheUserMessage() {
        let error: any Error = ChatError.http(status: 401, body: "secret")
        #expect(error.localizedDescription == ChatError(.unauthorized).userMessage)
    }
}
