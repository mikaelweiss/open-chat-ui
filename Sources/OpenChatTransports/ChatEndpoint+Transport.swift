import Foundation
import OpenChatModels

extension ChatEndpoint {
    /// Builds the transport that matches this endpoint's wire format.
    public func makeTransport(httpClient: any HTTPClient = URLSessionHTTPClient(), cache: WireFormatCache = .shared) -> any ChatTransport {
        switch wireFormat {
        case .openResponses:
            return OpenResponsesTransport(endpoint: self, httpClient: httpClient)
        case .chatCompletions:
            return ChatCompletionsTransport(endpoint: self, httpClient: httpClient)
        case .auto:
            return AutoTransport(endpoint: self, httpClient: httpClient, cache: cache)
        }
    }
}
