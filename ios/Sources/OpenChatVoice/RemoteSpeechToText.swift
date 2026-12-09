import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

/// ElevenLabs Scribe: `POST /v1/speech-to-text`.
public struct ElevenLabsSpeechToTextProvider: SpeechToTextProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.elevenlabs.io/v1")
    public static let defaultModel = "scribe_v2"

    public let id = "elevenlabs"
    public let displayName = "ElevenLabs"
    public var baseURL: URL
    public var model: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(auth: any AuthProvider, model: String = Self.defaultModel, baseURL: URL = Self.defaultBaseURL, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.auth = auth
        self.model = model
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    /// The unauthorized request. Exposed for tests.
    public func makeRequest(audio: AudioInput, options: TranscriptionOptions, boundary: String = "OpenChatBoundary-\(UUID().uuidString)") throws -> URLRequest {
        try VoiceHTTP.requireAudio(audio)
        var form = MultipartFormData(boundary: boundary)
        form.addField(name: "model_id", value: model)
        if let language = options.languageCode, !language.isEmpty {
            form.addField(name: "language_code", value: language)
        }
        form.addFile(name: "file", filename: audio.filename, mimeType: audio.mimeType, data: audio.data)
        var request = URLRequest(url: baseURL.appendingEndpointPath("speech-to-text"))
        request.httpMethod = "POST"
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = form.finalizedData()
        return request
    }

    public static func parseResponse(_ data: Data) throws -> Transcription {
        let json = try VoiceHTTP.jsonObject(data)
        guard let text = json["text"]?.stringValue else {
            throw ChatError(.invalidResponse, diagnostic: "ElevenLabs response had no text field")
        }
        return Transcription(text: text, languageCode: json["language_code"]?.stringValue)
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        let request = try makeRequest(audio: audio, options: options)
        let (_, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .elevenLabs, client: httpClient, providerID: id)
        return try Self.parseResponse(data)
    }
}

/// Shared request shape for OpenAI-compatible `audio/transcriptions` endpoints.
enum OpenAICompatibleTranscription {
    static func makeRequest(url: URL, model: String, audio: AudioInput, options: TranscriptionOptions, boundary: String) throws -> URLRequest {
        try VoiceHTTP.requireAudio(audio)
        var form = MultipartFormData(boundary: boundary)
        form.addField(name: "model", value: model)
        form.addField(name: "response_format", value: "json")
        if let language = options.languageCode, !language.isEmpty {
            // These endpoints take ISO 639-1 codes, so "en-US" becomes "en".
            let code = language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? language
            form.addField(name: "language", value: code.lowercased())
        }
        if let prompt = options.prompt, !prompt.isEmpty {
            form.addField(name: "prompt", value: prompt)
        }
        form.addFile(name: "file", filename: audio.filename, mimeType: audio.mimeType, data: audio.data)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = form.finalizedData()
        return request
    }

    static func parseResponse(_ data: Data) throws -> Transcription {
        let json = try VoiceHTTP.jsonObject(data)
        guard let text = json["text"]?.stringValue else {
            throw ChatError(.invalidResponse, diagnostic: "Transcription response had no text field")
        }
        return Transcription(text: text, languageCode: json["language"]?.stringValue, durationSeconds: json["duration"]?.doubleValue)
    }
}

/// Groq Whisper: `POST /openai/v1/audio/transcriptions`.
public struct GroqSpeechToTextProvider: SpeechToTextProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.groq.com/openai/v1")
    public static let defaultModel = "whisper-large-v3-turbo"

    public let id = "groq"
    public let displayName = "Groq"
    public var baseURL: URL
    public var model: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(auth: any AuthProvider, model: String = Self.defaultModel, baseURL: URL = Self.defaultBaseURL, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.auth = auth
        self.model = model
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(audio: AudioInput, options: TranscriptionOptions, boundary: String = "OpenChatBoundary-\(UUID().uuidString)") throws -> URLRequest {
        try OpenAICompatibleTranscription.makeRequest(url: baseURL.appendingEndpointPath("audio/transcriptions"), model: model, audio: audio, options: options, boundary: boundary)
    }

    public static func parseResponse(_ data: Data) throws -> Transcription {
        try OpenAICompatibleTranscription.parseResponse(data)
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        let request = try makeRequest(audio: audio, options: options)
        let (_, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .bearer, client: httpClient, providerID: id)
        return try Self.parseResponse(data)
    }
}

/// OpenAI: `POST /v1/audio/transcriptions`.
public struct OpenAISpeechToTextProvider: SpeechToTextProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.openai.com/v1")
    public static let defaultModel = "gpt-4o-transcribe"

    public let id = "openai"
    public let displayName = "OpenAI"
    public var baseURL: URL
    public var model: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(auth: any AuthProvider, model: String = Self.defaultModel, baseURL: URL = Self.defaultBaseURL, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.auth = auth
        self.model = model
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(audio: AudioInput, options: TranscriptionOptions, boundary: String = "OpenChatBoundary-\(UUID().uuidString)") throws -> URLRequest {
        try OpenAICompatibleTranscription.makeRequest(url: baseURL.appendingEndpointPath("audio/transcriptions"), model: model, audio: audio, options: options, boundary: boundary)
    }

    public static func parseResponse(_ data: Data) throws -> Transcription {
        try OpenAICompatibleTranscription.parseResponse(data)
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        let request = try makeRequest(audio: audio, options: options)
        let (_, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .bearer, client: httpClient, providerID: id)
        return try Self.parseResponse(data)
    }
}

/// Deepgram: `POST /v1/listen` with the raw audio as the body.
public struct DeepgramSpeechToTextProvider: SpeechToTextProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.deepgram.com/v1")
    public static let defaultModel = "nova-3"

    public let id = "deepgram"
    public let displayName = "Deepgram"
    public var baseURL: URL
    public var model: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(auth: any AuthProvider, model: String = Self.defaultModel, baseURL: URL = Self.defaultBaseURL, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.auth = auth
        self.model = model
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(audio: AudioInput, options: TranscriptionOptions) throws -> URLRequest {
        try VoiceHTTP.requireAudio(audio)
        var queryItems = [
            URLQueryItem(name: "model", value: model),
            URLQueryItem(name: "smart_format", value: "true")
        ]
        if let language = options.languageCode, !language.isEmpty {
            queryItems.append(URLQueryItem(name: "language", value: language))
        }
        var components = URLComponents(url: baseURL.appendingEndpointPath("listen"), resolvingAgainstBaseURL: false)
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw ChatError(.notConfigured, diagnostic: "Could not build Deepgram URL from \(baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(audio.mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = audio.data
        return request
    }

    public static func parseResponse(_ data: Data) throws -> Transcription {
        let json = try VoiceHTTP.jsonObject(data)
        guard let alternative = json["results"]?["channels"]?[0]?["alternatives"]?[0],
              let text = alternative["transcript"]?.stringValue else {
            throw ChatError(.invalidResponse, diagnostic: "Deepgram response had no transcript")
        }
        let language = json["results"]?["channels"]?[0]?["detected_language"]?.stringValue
        return Transcription(text: text, languageCode: language, durationSeconds: json["metadata"]?["duration"]?.doubleValue)
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        let request = try makeRequest(audio: audio, options: options)
        let (_, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .deepgram, client: httpClient, providerID: id)
        return try Self.parseResponse(data)
    }
}

extension SpeechToTextProvider where Self == ElevenLabsSpeechToTextProvider {
    public static func elevenLabs(auth: any AuthProvider, model: String = ElevenLabsSpeechToTextProvider.defaultModel, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        ElevenLabsSpeechToTextProvider(auth: auth, model: model, httpClient: httpClient)
    }
}

extension SpeechToTextProvider where Self == GroqSpeechToTextProvider {
    public static func groq(auth: any AuthProvider, model: String = GroqSpeechToTextProvider.defaultModel, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        GroqSpeechToTextProvider(auth: auth, model: model, httpClient: httpClient)
    }
}

extension SpeechToTextProvider where Self == OpenAISpeechToTextProvider {
    public static func openAI(auth: any AuthProvider, model: String = OpenAISpeechToTextProvider.defaultModel, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        OpenAISpeechToTextProvider(auth: auth, model: model, httpClient: httpClient)
    }
}

extension SpeechToTextProvider where Self == DeepgramSpeechToTextProvider {
    public static func deepgram(auth: any AuthProvider, model: String = DeepgramSpeechToTextProvider.defaultModel, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        DeepgramSpeechToTextProvider(auth: auth, model: model, httpClient: httpClient)
    }
}
