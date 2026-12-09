import Foundation

/// Canonical streaming events every transport emits, modeled on Open Responses semantic events.
///
/// Consumers accumulate deltas by `itemID`. Completed tool calls arrive as one `toolCallCompleted`
/// event once their arguments are final.
public enum ChatStreamEvent: Sendable, Hashable {
    case responseStarted(responseID: String?, model: String?)
    case textDelta(itemID: String, delta: String)
    case reasoningSummaryDelta(itemID: String, delta: String)
    case reasoningTextDelta(itemID: String, delta: String)
    /// Final reasoning item, including any encrypted content to round-trip.
    case reasoningCompleted(ReasoningItem)
    case toolCallStarted(itemID: String, callID: String, name: String)
    case toolCallArgumentsDelta(itemID: String, delta: String)
    case toolCallCompleted(ToolCallItem)
    /// Output of a tool that ran on the server, such as a hosted search or MCP call.
    case toolResult(ToolResultItem)
    case citation(itemID: String, Citation)
    case artifact(ArtifactItem)
    case usage(TokenUsage)
    /// Position of the most recent event in a resumable run. Resuming after it skips everything already applied.
    case sequence(Int)
    case completed(responseID: String?, finishReason: FinishReason)
}

/// A failure with separate plain-language copy for people and technical detail for logs.
public struct ChatError: Error, Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case offline
        case network
        case timeout
        case unauthorized
        case forbidden
        case rateLimited
        case notFound
        case unsupportedEndpoint
        case serverUnavailable
        case invalidRequest
        case contextTooLong
        case contentFiltered
        case invalidResponse
        case cancelled
        case notConfigured
        case permissionDenied
        case toolFailed
        case storageFailed
        case unknown
    }

    public var kind: Kind
    /// Technical detail for `OSLog` only. Never show this in the UI.
    public var diagnosticMessage: String
    public var httpStatus: Int?
    public var retryAfter: TimeInterval?

    public init(_ kind: Kind, diagnostic: String = "", httpStatus: Int? = nil, retryAfter: TimeInterval? = nil) {
        self.kind = kind
        self.diagnosticMessage = diagnostic
        self.httpStatus = httpStatus
        self.retryAfter = retryAfter
    }

    /// Fixed, plain-language copy. It never includes status codes, URLs, or payload text.
    public var userMessage: String {
        switch kind {
        case .offline: return "You're offline. Check your connection and try again."
        case .network: return "Couldn't reach the server. Check your connection and try again."
        case .timeout: return "The server took too long to respond. Try again."
        case .unauthorized: return "Your API key wasn't accepted. Check it in Settings."
        case .forbidden: return "This account doesn't have access to that model."
        case .rateLimited: return "Too many requests right now. Wait a moment and try again."
        case .notFound: return "That model or service couldn't be found. Check your settings."
        case .unsupportedEndpoint: return "This server doesn't support that kind of request."
        case .serverUnavailable: return "The service is having trouble right now. Try again in a moment."
        case .invalidRequest: return "The request couldn't be processed. Try rephrasing or removing attachments."
        case .contextTooLong: return "This conversation is too long for the model. Start a new chat to continue."
        case .contentFiltered: return "The response was blocked by the provider's content filter."
        case .invalidResponse: return "The response couldn't be read. Try again."
        case .cancelled: return "Response stopped."
        case .notConfigured: return "This feature isn't set up yet."
        case .permissionDenied: return "Permission is off. You can turn it on in Settings."
        case .toolFailed: return "A tool couldn't finish its work."
        case .storageFailed: return "Your chats couldn't be saved on this device."
        case .unknown: return "Something went wrong. Try again."
        }
    }

    public var isRetryable: Bool {
        switch kind {
        case .offline, .network, .timeout, .rateLimited, .serverUnavailable, .invalidResponse, .unknown: return true
        default: return false
        }
    }

    /// Maps an HTTP failure to a kind. The body and status go to the diagnostic message only.
    public static func http(status: Int, body: String = "", retryAfter: TimeInterval? = nil) -> ChatError {
        let lowered = body.lowercased()
        let kind: Kind
        switch status {
        case 400, 422:
            if lowered.contains("context") && (lowered.contains("length") || lowered.contains("window") || lowered.contains("too long")) {
                kind = .contextTooLong
            } else {
                kind = .invalidRequest
            }
        case 401: kind = .unauthorized
        case 402, 403: kind = .forbidden
        case 404: kind = .notFound
        case 405, 501: kind = .unsupportedEndpoint
        case 408, 504: kind = .timeout
        case 413: kind = .contextTooLong
        case 429: kind = .rateLimited
        case 500...599: kind = .serverUnavailable
        default: kind = .unknown
        }
        let snippet = body.count > 2_000 ? String(body.prefix(2_000)) + "…" : body
        return ChatError(kind, diagnostic: "HTTP \(status): \(snippet)", httpStatus: status, retryAfter: retryAfter)
    }

    /// Wraps any error, preserving a `ChatError` as is.
    public static func wrap(_ error: any Error) -> ChatError {
        if let chatError = error as? ChatError { return chatError }
        if error is CancellationError { return ChatError(.cancelled, diagnostic: "Task cancelled") }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return ChatError(.offline, diagnostic: String(describing: urlError))
            case .timedOut:
                return ChatError(.timeout, diagnostic: String(describing: urlError))
            case .cancelled:
                return ChatError(.cancelled, diagnostic: String(describing: urlError))
            default:
                return ChatError(.network, diagnostic: String(describing: urlError))
            }
        }
        if error is DecodingError {
            return ChatError(.invalidResponse, diagnostic: String(describing: error))
        }
        return ChatError(.unknown, diagnostic: String(describing: error))
    }
}

extension ChatError: LocalizedError {
    public var errorDescription: String? { userMessage }
}
