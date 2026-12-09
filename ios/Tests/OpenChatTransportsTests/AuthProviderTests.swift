import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Auth providers")
struct AuthProviderTests {
    private let base = URLRequest(url: URL(string: "https://api.example.com/v1/responses")!)

    @Test func apiKeyDefaultsToBearer() async throws {
        let request = try await ChatAuth.apiKey(" sk-123 \n").authorize(base)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-123")
    }

    @Test(arguments: [
        (AuthScheme.anthropic, "x-api-key", "key"),
        (AuthScheme.elevenLabs, "xi-api-key", "key"),
        (AuthScheme.deepgram, "Authorization", "Token key"),
        (AuthScheme.cartesia, "X-API-Key", "key"),
        (AuthScheme.gemini, "x-goog-api-key", "key")
    ])
    func apiKeyUsesProviderScheme(scheme: AuthScheme, header: String, expected: String) async throws {
        let request = try await ChatAuth.apiKey("key").authorize(base, scheme: scheme)
        #expect(request.value(forHTTPHeaderField: header) == expected)
        if header != "Authorization" {
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        }
    }

    @Test func bearerTokenIsFetchedPerRequestAndAlwaysBearer() async throws {
        let counter = Counter()
        let auth = ChatAuth.bearerToken { "token-\(await counter.next())" }
        let first = try await auth.authorize(base, scheme: .elevenLabs)
        let second = try await auth.authorize(base)
        #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(first.value(forHTTPHeaderField: "xi-api-key") == nil)
        #expect(second.value(forHTTPHeaderField: "Authorization") == "Bearer token-2")
    }

    @Test func customSignerControlsTheRequest() async throws {
        let auth = ChatAuth.custom { request in
            var request = request
            request.setValue("signed", forHTTPHeaderField: "X-Signature")
            return request
        }
        let request = try await auth.authorize(base, scheme: .anthropic)
        #expect(request.value(forHTTPHeaderField: "X-Signature") == "signed")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
    }

    @Test func noneLeavesRequestUntouched() async throws {
        let request = try await ChatAuth.none.authorize(base)
        #expect(request.allHTTPHeaderFields?.isEmpty ?? true)
    }

    @Test func emptyKeyThrowsNotConfigured() async throws {
        await #expect {
            _ = try await ChatAuth.apiKey("   ").authorize(base)
        } throws: { error in
            (error as? ChatError)?.kind == .notConfigured
        }
        await #expect {
            _ = try await ChatAuth.bearerToken { "" }.authorize(base)
        } throws: { error in
            (error as? ChatError)?.kind == .notConfigured
        }
    }

    @Test func bearerTokenFetchFailurePropagates() async throws {
        struct Offline: Error {}
        await #expect(throws: Offline.self) {
            _ = try await ChatAuth.bearerToken { throw Offline() }.authorize(base)
        }
    }

    @Test func transportsApplyAuthToRequests() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: "data: [DONE]\n\n"))
        let endpoint = ChatEndpoint.deepInfra(auth: .apiKey("di-key"), model: "m")
        _ = try await TransportTestSupport.collect(endpoint.makeTransport(httpClient: client).send(ChatRequest(model: "m", items: [])))
        #expect(client.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer di-key")
    }
}

private actor Counter {
    private var value = 0
    func next() -> Int {
        value += 1
        return value
    }
}
