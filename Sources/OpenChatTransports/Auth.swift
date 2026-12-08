import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif
import OpenChatModels

/// How a provider expects a static key to be presented.
public enum AuthScheme: Sendable, Hashable {
    /// `Authorization: Bearer <key>`
    case bearer
    /// A named header with an optional value prefix, for example `x-api-key` or `Authorization: Token <key>`.
    case header(name: String, prefix: String = "")

    public static let anthropic = AuthScheme.header(name: "x-api-key")
    public static let elevenLabs = AuthScheme.header(name: "xi-api-key")
    public static let deepgram = AuthScheme.header(name: "Authorization", prefix: "Token ")
    public static let cartesia = AuthScheme.header(name: "X-API-Key")
    public static let gemini = AuthScheme.header(name: "x-goog-api-key")
}

/// Adds credentials to outgoing requests. Shared by chat transports and voice providers.
public protocol AuthProvider: Sendable {
    /// Returns `request` with credentials applied. `scheme` tells static keys how the provider expects them.
    func authorize(_ request: URLRequest, scheme: AuthScheme) async throws -> URLRequest
}

extension AuthProvider {
    public func authorize(_ request: URLRequest) async throws -> URLRequest {
        try await authorize(request, scheme: .bearer)
    }
}

public enum ChatAuth: AuthProvider {
    /// A key stored in memory, presented using the provider's scheme.
    case apiKey(String)
    /// A key read from the Keychain (generic password) on each request.
    case keychain(service: String, account: String)
    /// A short-lived token fetched on demand, for example from your own backend. Always sent as `Bearer`.
    case bearerToken(@Sendable () async throws -> String)
    /// Full control over the request, for proxies that sign requests themselves.
    case custom(@Sendable (URLRequest) async throws -> URLRequest)
    /// No credentials, for local servers such as Ollama or LM Studio.
    case none

    public func authorize(_ request: URLRequest, scheme: AuthScheme) async throws -> URLRequest {
        switch self {
        case .apiKey(let key):
            return try Self.apply(key: key, scheme: scheme, to: request)
        case .keychain(let service, let account):
            let key = try KeychainReader.readPassword(service: service, account: account)
            return try Self.apply(key: key, scheme: scheme, to: request)
        case .bearerToken(let fetch):
            let token = try await fetch()
            return try Self.apply(key: token, scheme: .bearer, to: request)
        case .custom(let sign):
            return try await sign(request)
        case .none:
            return request
        }
    }

    static func apply(key: String, scheme: AuthScheme, to request: URLRequest) throws -> URLRequest {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ChatError(.notConfigured, diagnostic: "Empty credential")
        }
        var request = request
        switch scheme {
        case .bearer:
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        case .header(let name, let prefix):
            request.setValue(prefix + trimmed, forHTTPHeaderField: name)
        }
        return request
    }
}

enum KeychainReader {
    static func readPassword(service: String, account: String) throws -> String {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw ChatError(.notConfigured, diagnostic: "Keychain lookup failed with OSStatus \(status) for service \(service)")
        }
        return value
        #else
        throw ChatError(.notConfigured, diagnostic: "Keychain is unavailable on this platform")
        #endif
    }
}
