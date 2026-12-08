import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

enum VoiceHTTP {
    static let log = OpenChatLog(category: "Voice")

    /// Authorizes and sends a request, mapping every failure to a `ChatError`.
    static func send(_ request: URLRequest, auth: any AuthProvider, scheme: AuthScheme, client: any HTTPClient, providerID: String) async throws -> (HTTPResponseHead, Data) {
        do {
            let authorized = try await auth.authorize(request, scheme: scheme)
            let (head, data) = try await client.data(for: authorized)
            guard head.isSuccess else {
                throw ChatError.http(status: head.statusCode, body: String(decoding: data.prefix(8_192), as: UTF8.self), retryAfter: head.retryAfter)
            }
            return (head, data)
        } catch {
            let chatError = ChatError.wrap(error)
            log.error("\(providerID) request failed: \(chatError.diagnosticMessage)")
            throw chatError
        }
    }

    static func jsonObject(_ data: Data) throws -> JSONValue {
        guard !data.isEmpty, let json = JSONValue.parse(data), json.objectValue != nil else {
            throw ChatError(.invalidResponse, diagnostic: "Expected a JSON object, got \(data.count) bytes: \(String(decoding: data.prefix(512), as: UTF8.self))")
        }
        return json
    }

    static func encode(_ json: JSONValue) -> Data {
        Data(json.jsonString().utf8)
    }

    /// Validates synthesized audio and labels it with the response MIME type when present.
    static func speech(from data: Data, head: HTTPResponseHead, fallbackMimeType: String) throws -> SynthesizedSpeech {
        guard !data.isEmpty else {
            throw ChatError(.invalidResponse, diagnostic: "Speech response was empty")
        }
        let contentType = head.headers["content-type"]?
            .split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if let contentType, contentType.hasPrefix("application/json") || contentType.hasPrefix("text/") {
            throw ChatError(.invalidResponse, diagnostic: "Speech response was \(contentType), not audio: \(String(decoding: data.prefix(512), as: UTF8.self))")
        }
        let mimeType = (contentType?.hasPrefix("audio/") ?? false) ? contentType ?? fallbackMimeType : fallbackMimeType
        return SynthesizedSpeech(data: data, mimeType: mimeType)
    }

    static func requireText(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ChatError(.invalidRequest, diagnostic: "Text to speak was empty")
        }
        return trimmed
    }

    static func requireAudio(_ audio: AudioInput) throws {
        guard !audio.data.isEmpty else {
            throw ChatError(.invalidRequest, diagnostic: "Audio to transcribe was empty")
        }
    }

    static func url(_ string: String) -> URL {
        guard let url = URL(string: string) else { preconditionFailure("Invalid preset URL: \(string)") }
        return url
    }
}
