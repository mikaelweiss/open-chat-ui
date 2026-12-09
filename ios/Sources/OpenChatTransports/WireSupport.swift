import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels

/// Maps provider error codes found inside streamed payloads onto `ChatError` kinds.
/// The provider's message only ever reaches `diagnosticMessage`.
public enum ProviderErrorMapping {
    public static func error(code: String?, type: String? = nil, message: String?, status: Int? = nil) -> ChatError {
        if let status, !(200..<300).contains(status) {
            var error = ChatError.http(status: status, body: message ?? "")
            error.diagnosticMessage = "Provider error \(code ?? type ?? "unknown") (HTTP \(status)): \(message ?? "")"
            return error
        }
        let key = [code, type].compactMap { $0?.lowercased() }.joined(separator: " ")
        let kind: ChatError.Kind
        if key.contains("rate_limit") || key.contains("insufficient_quota") || key.contains("too_many") {
            kind = .rateLimited
        } else if key.contains("context_length") || key.contains("context_window") || key.contains("too_long") {
            kind = .contextTooLong
        } else if key.contains("invalid_api_key") || key.contains("authentication") || key.contains("unauthorized") {
            kind = .unauthorized
        } else if key.contains("permission") || key.contains("forbidden") {
            kind = .forbidden
        } else if key.contains("content_filter") || key.contains("content_policy") || key.contains("safety") {
            kind = .contentFiltered
        } else if key.contains("not_found") || key.contains("model_not_found") {
            kind = .notFound
        } else if key.contains("invalid") {
            kind = .invalidRequest
        } else if key.contains("server") || key.contains("overloaded") || key.contains("unavailable") || key.contains("timeout") {
            kind = .serverUnavailable
        } else {
            kind = .unknown
        }
        return ChatError(kind, diagnostic: "Provider error \(code ?? type ?? "unknown"): \(message ?? "")")
    }

    /// Reads `{code, type, message}` from either the object itself or a nested `error` object.
    static func error(from json: JSONValue) -> ChatError {
        let object = json["error"]?.objectValue != nil ? (json["error"] ?? json) : json
        let code = object["code"]?.stringValue ?? object["code"]?.intValue.map(String.init)
        return error(code: code, type: object["type"]?.stringValue, message: object["message"]?.stringValue)
    }
}

enum WireSupport {
    static let log = OpenChatLog(category: "Transports")

    static func encode(_ value: JSONValue) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        do {
            return try encoder.encode(value)
        } catch {
            throw ChatError(.invalidRequest, diagnostic: "Could not encode request body: \(error)")
        }
    }

    static func makeStreamingRequest(url: URL, body: JSONValue, extraHeaders: [String: String], auth: any AuthProvider) async throws -> URLRequest {
        let request = URLRequest.jsonPost(url: url, body: try encode(body), accept: "text/event-stream", headers: extraHeaders)
        return try await auth.authorize(request, scheme: .bearer)
    }

    static func usage(input: JSONValue?, output: JSONValue?, cached: JSONValue?, reasoning: JSONValue?) -> TokenUsage {
        TokenUsage(
            inputTokens: input?.intValue ?? 0,
            outputTokens: output?.intValue ?? 0,
            reasoningTokens: reasoning?.intValue ?? 0,
            cachedInputTokens: cached?.intValue ?? 0
        )
    }
}
