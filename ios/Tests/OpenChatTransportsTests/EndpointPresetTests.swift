import Foundation
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Endpoint presets")
struct EndpointPresetTests {
    struct Expectation: Sendable, CustomTestStringConvertible {
        let name: String
        let endpoint: ChatEndpoint
        let baseURL: String
        let format: WireFormat
        var testDescription: String { name }
    }

    static let auth = ChatAuth.apiKey("k")

    static let presets: [Expectation] = [
        .init(name: "OpenAI", endpoint: .openAI(auth: auth, model: "m"), baseURL: "https://api.openai.com/v1", format: .openResponses),
        .init(name: "OpenRouter", endpoint: .openRouter(auth: auth, model: "m"), baseURL: "https://openrouter.ai/api/v1", format: .openResponses),
        .init(name: "Baseten", endpoint: .baseten(auth: auth, model: "m"), baseURL: "https://inference.baseten.co/v1", format: .openResponses),
        .init(name: "Baseten dedicated", endpoint: .basetenDedicated(modelID: "abc123", auth: auth, model: "m"), baseURL: "https://model-abc123.api.baseten.co/environments/production/sync/v1", format: .chatCompletions),
        .init(name: "Fireworks", endpoint: .fireworks(auth: auth, model: "m"), baseURL: "https://api.fireworks.ai/inference/v1", format: .openResponses),
        .init(name: "DeepInfra", endpoint: .deepInfra(auth: auth, model: "m"), baseURL: "https://api.deepinfra.com/v1/openai", format: .chatCompletions),
        .init(name: "Together", endpoint: .together(auth: auth, model: "m"), baseURL: "https://api.together.xyz/v1", format: .openResponses),
        .init(name: "Groq", endpoint: .groq(auth: auth, model: "m"), baseURL: "https://api.groq.com/openai/v1", format: .openResponses),
        .init(name: "Cerebras", endpoint: .cerebras(auth: auth, model: "m"), baseURL: "https://api.cerebras.ai/v1", format: .chatCompletions),
        .init(name: "xAI", endpoint: .xAI(auth: auth, model: "m"), baseURL: "https://api.x.ai/v1", format: .openResponses),
        .init(name: "DeepSeek", endpoint: .deepSeek(auth: auth, model: "m"), baseURL: "https://api.deepseek.com/v1", format: .openResponses),
        .init(name: "Mistral", endpoint: .mistral(auth: auth, model: "m"), baseURL: "https://api.mistral.ai/v1", format: .openResponses),
        .init(name: "Gemini compat", endpoint: .geminiOpenAICompat(auth: auth, model: "m"), baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", format: .chatCompletions),
        .init(name: "Ollama", endpoint: .ollama(model: "m"), baseURL: "http://localhost:11434/v1", format: .openResponses),
        .init(name: "LM Studio", endpoint: .lmStudio(model: "m"), baseURL: "http://localhost:1234/v1", format: .openResponses),
        .init(name: "Proxy", endpoint: .proxy(baseURL: URL(string: "https://chat.example.com/api")!, auth: auth, model: "m"), baseURL: "https://chat.example.com/api", format: .openResponses)
    ]

    @Test(arguments: presets)
    func presetMatchesParityTable(_ expectation: Expectation) {
        #expect(expectation.endpoint.baseURL.absoluteString == expectation.baseURL)
        #expect(expectation.endpoint.wireFormat == expectation.format)
        #expect(expectation.endpoint.model == "m")
        #expect(expectation.endpoint.historyMode == .stateless)
    }

    @Test(arguments: presets)
    func makeTransportMatchesWireFormat(_ expectation: Expectation) {
        let transport = expectation.endpoint.makeTransport()
        switch expectation.format {
        case .openResponses: #expect(transport is OpenResponsesTransport)
        case .chatCompletions: #expect(transport is ChatCompletionsTransport)
        case .auto: #expect(transport is AutoTransport)
        }
    }

    @Test func providerIDsAreUnique() {
        let ids = Self.presets.map(\.endpoint.providerID)
        #expect(Set(ids).count == ids.count)
    }

    @Test func openRouterSendsAttributionHeaders() async throws {
        let endpoint = ChatEndpoint.openRouter(auth: Self.auth, model: "m", appURL: URL(string: "https://app.example.com")!, appName: "Demo App")
        #expect(endpoint.extraHeaders == ["HTTP-Referer": "https://app.example.com", "X-Title": "Demo App"])
        #expect(ChatEndpoint.openRouter(auth: Self.auth, model: "m").extraHeaders.isEmpty)

        let client = MockHTTPClient(response: MockHTTPResponse(text: ""))
        _ = try await TransportTestSupport.collect(endpoint.makeTransport(httpClient: client).send(ChatRequest(model: "m", items: [])))
        #expect(client.requests.first?.value(forHTTPHeaderField: "X-Title") == "Demo App")
    }

    @Test func localPresetsNeedNoKeyAndAcceptCustomURLs() {
        let custom = ChatEndpoint.ollama(baseURL: URL(string: "http://192.168.1.20:11434/v1")!, model: "m")
        #expect(custom.baseURL.absoluteString == "http://192.168.1.20:11434/v1")
        if case .none = custom.auth {} else { Issue.record("Ollama should default to no auth") }
    }

    @Test func dedicatedModelIDCannotInjectIntoHost() {
        let endpoint = ChatEndpoint.basetenDedicated(modelID: "abc/../evil.com?x=", auth: Self.auth, model: "m")
        #expect(endpoint.baseURL.host() == "model-abcevilcomx.api.baseten.co")
    }
}
