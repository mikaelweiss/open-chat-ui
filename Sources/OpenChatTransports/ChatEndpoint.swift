import Foundation
import OpenChatModels

/// Where and how to reach a model. Presets cover the providers in `docs/transport-parity.md`.
public struct ChatEndpoint: Sendable {
    public var providerID: String
    public var displayName: String
    /// Base URL that `responses` or `chat/completions` is appended to.
    public var baseURL: URL
    public var wireFormat: WireFormat
    public var auth: ChatAuth
    public var model: String
    public var historyMode: HistoryMode
    public var extraHeaders: [String: String]
    /// Runs responses as server-side background runs that survive the app being suspended or closed,
    /// and re-attaches to them later. Needs an Open Responses server that supports `background: true`
    /// with stored responses, such as your own proxy. Off by default.
    public var backgroundRuns: Bool

    public init(
        providerID: String,
        displayName: String,
        baseURL: URL,
        wireFormat: WireFormat,
        auth: ChatAuth,
        model: String,
        historyMode: HistoryMode = .stateless,
        extraHeaders: [String: String] = [:],
        backgroundRuns: Bool = false
    ) {
        self.providerID = providerID
        self.displayName = displayName
        self.baseURL = baseURL
        self.wireFormat = wireFormat
        self.auth = auth
        self.model = model
        self.historyMode = historyMode
        self.extraHeaders = extraHeaders
        self.backgroundRuns = backgroundRuns
    }

    private static func url(_ string: String) -> URL {
        // Preset URLs are compile-time constants; a failure here is a programming error.
        guard let url = URL(string: string) else { preconditionFailure("Invalid preset URL: \(string)") }
        return url
    }

    public static func openAI(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "openai", displayName: "OpenAI", baseURL: url("https://api.openai.com/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func openRouter(auth: ChatAuth, model: String, appURL: URL? = nil, appName: String? = nil) -> ChatEndpoint {
        var headers: [String: String] = [:]
        if let appURL { headers["HTTP-Referer"] = appURL.absoluteString }
        if let appName { headers["X-Title"] = appName }
        return ChatEndpoint(providerID: "openrouter", displayName: "OpenRouter", baseURL: url("https://openrouter.ai/api/v1"), wireFormat: .openResponses, auth: auth, model: model, extraHeaders: headers)
    }

    public static func baseten(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "baseten", displayName: "Baseten", baseURL: url("https://inference.baseten.co/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    /// A dedicated Baseten deployment, addressed by its model ID.
    public static func basetenDedicated(modelID: String, auth: ChatAuth, model: String) -> ChatEndpoint {
        let safeID = modelID.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return ChatEndpoint(
            providerID: "baseten-dedicated",
            displayName: "Baseten",
            baseURL: url("https://model-\(safeID).api.baseten.co/environments/production/sync/v1"),
            wireFormat: .chatCompletions,
            auth: auth,
            model: model
        )
    }

    public static func fireworks(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "fireworks", displayName: "Fireworks AI", baseURL: url("https://api.fireworks.ai/inference/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func deepInfra(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "deepinfra", displayName: "DeepInfra", baseURL: url("https://api.deepinfra.com/v1/openai"), wireFormat: .chatCompletions, auth: auth, model: model)
    }

    public static func together(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "together", displayName: "Together AI", baseURL: url("https://api.together.xyz/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func groq(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "groq", displayName: "Groq", baseURL: url("https://api.groq.com/openai/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func cerebras(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "cerebras", displayName: "Cerebras", baseURL: url("https://api.cerebras.ai/v1"), wireFormat: .chatCompletions, auth: auth, model: model)
    }

    public static func xAI(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "xai", displayName: "xAI", baseURL: url("https://api.x.ai/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func deepSeek(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "deepseek", displayName: "DeepSeek", baseURL: url("https://api.deepseek.com/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func mistral(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(providerID: "mistral", displayName: "Mistral", baseURL: url("https://api.mistral.ai/v1"), wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func geminiOpenAICompat(auth: ChatAuth, model: String) -> ChatEndpoint {
        ChatEndpoint(
            providerID: "gemini-openai",
            displayName: "Gemini",
            baseURL: url("https://generativelanguage.googleapis.com/v1beta/openai"),
            wireFormat: .chatCompletions,
            auth: auth,
            model: model
        )
    }

    public static func ollama(baseURL: URL = URL(string: "http://localhost:11434/v1")!, model: String, auth: ChatAuth = .none) -> ChatEndpoint {
        ChatEndpoint(providerID: "ollama", displayName: "Ollama", baseURL: baseURL, wireFormat: .openResponses, auth: auth, model: model)
    }

    public static func lmStudio(baseURL: URL = URL(string: "http://localhost:1234/v1")!, model: String, auth: ChatAuth = .none) -> ChatEndpoint {
        ChatEndpoint(providerID: "lmstudio", displayName: "LM Studio", baseURL: baseURL, wireFormat: .openResponses, auth: auth, model: model)
    }

    /// Your own backend or any OpenAI-compatible server. Opt into `.auto` to fall back on 404 or 405.
    /// Set `backgroundRuns` when the server keeps responses running after the app disconnects.
    public static func proxy(baseURL: URL, wireFormat: WireFormat = .openResponses, auth: ChatAuth, model: String, backgroundRuns: Bool = false) -> ChatEndpoint {
        ChatEndpoint(providerID: "proxy", displayName: "Custom server", baseURL: baseURL, wireFormat: wireFormat, auth: auth, model: model, backgroundRuns: backgroundRuns)
    }
}
