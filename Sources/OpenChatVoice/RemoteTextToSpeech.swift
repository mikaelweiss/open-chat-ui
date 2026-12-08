import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports

/// ElevenLabs: `POST /v1/text-to-speech/{voice_id}`.
public struct ElevenLabsTextToSpeechProvider: TextToSpeechProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.elevenlabs.io/v1")
    public static let defaultModel = "eleven_multilingual_v2"
    public static let defaultOutputFormat = "mp3_44100_128"

    public let id = "elevenlabs"
    public let displayName = "ElevenLabs"
    public var baseURL: URL
    public var model: String
    public var voiceID: String
    public var outputFormat: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(
        auth: any AuthProvider,
        voiceID: String,
        model: String = Self.defaultModel,
        outputFormat: String = Self.defaultOutputFormat,
        baseURL: URL = Self.defaultBaseURL,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.auth = auth
        self.voiceID = voiceID
        self.model = model
        self.outputFormat = outputFormat
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(text: String, options: SpeechOptions) throws -> URLRequest {
        let input = try VoiceHTTP.requireText(text)
        let voice = (options.voiceID ?? voiceID).trimmingCharacters(in: .whitespacesAndNewlines)
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;%")
        guard !voice.isEmpty, let escapedVoice = voice.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw ChatError(.notConfigured, diagnostic: "ElevenLabs voice ID is missing")
        }
        var components = URLComponents(url: baseURL.appendingEndpointPath("text-to-speech"), resolvingAgainstBaseURL: false)
        components?.percentEncodedPath += "/" + escapedVoice
        components?.queryItems = [URLQueryItem(name: "output_format", value: outputFormat)]
        guard let url = components?.url else {
            throw ChatError(.notConfigured, diagnostic: "Could not build ElevenLabs URL for voice \(voice)")
        }
        var body: [String: JSONValue] = ["text": .string(input), "model_id": .string(model)]
        if let language = options.languageCode, !language.isEmpty {
            body["language_code"] = .string(language)
        }
        if let speed = options.speed {
            body["voice_settings"] = ["speed": .number(min(max(speed, 0.7), 1.2))]
        }
        var request = URLRequest.jsonPost(url: url, body: VoiceHTTP.encode(.object(body)), accept: "audio/mpeg")
        request.timeoutInterval = 60
        return request
    }

    public func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        let request = try makeRequest(text: text, options: options)
        let (head, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .elevenLabs, client: httpClient, providerID: id)
        return try VoiceHTTP.speech(from: data, head: head, fallbackMimeType: "audio/mpeg")
    }
}

/// Groq Orpheus: `POST /openai/v1/audio/speech`.
public struct GroqTextToSpeechProvider: TextToSpeechProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.groq.com/openai/v1")
    public static let defaultModel = "canopylabs/orpheus-v1-english"
    public static let defaultVoice = "troy"

    public let id = "groq"
    public let displayName = "Groq"
    public var baseURL: URL
    public var model: String
    public var voice: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(auth: any AuthProvider, model: String = Self.defaultModel, voice: String = Self.defaultVoice, baseURL: URL = Self.defaultBaseURL, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.auth = auth
        self.model = model
        self.voice = voice
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(text: String, options: SpeechOptions) throws -> URLRequest {
        let input = try VoiceHTTP.requireText(text)
        var body: [String: JSONValue] = [
            "model": .string(model),
            "voice": .string(options.voiceID ?? voice),
            "input": .string(input),
            "response_format": "wav"
        ]
        if let speed = options.speed {
            body["speed"] = .number(speed)
        }
        return URLRequest.jsonPost(url: baseURL.appendingEndpointPath("audio/speech"), body: VoiceHTTP.encode(.object(body)), accept: "audio/wav")
    }

    public func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        let request = try makeRequest(text: text, options: options)
        let (head, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .bearer, client: httpClient, providerID: id)
        return try VoiceHTTP.speech(from: data, head: head, fallbackMimeType: "audio/wav")
    }
}

/// OpenAI: `POST /v1/audio/speech`.
public struct OpenAITextToSpeechProvider: TextToSpeechProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.openai.com/v1")
    public static let defaultModel = "gpt-4o-mini-tts"
    public static let defaultVoice = "alloy"

    public let id = "openai"
    public let displayName = "OpenAI"
    public var baseURL: URL
    public var model: String
    public var voice: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(auth: any AuthProvider, model: String = Self.defaultModel, voice: String = Self.defaultVoice, baseURL: URL = Self.defaultBaseURL, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.auth = auth
        self.model = model
        self.voice = voice
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(text: String, options: SpeechOptions) throws -> URLRequest {
        let input = try VoiceHTTP.requireText(text)
        var body: [String: JSONValue] = [
            "model": .string(model),
            "voice": .string(options.voiceID ?? voice),
            "input": .string(input),
            "response_format": "mp3"
        ]
        if let instructions = options.instructions, !instructions.isEmpty {
            body["instructions"] = .string(instructions)
        }
        if let speed = options.speed {
            body["speed"] = .number(min(max(speed, 0.25), 4))
        }
        return URLRequest.jsonPost(url: baseURL.appendingEndpointPath("audio/speech"), body: VoiceHTTP.encode(.object(body)), accept: "audio/mpeg")
    }

    public func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        let request = try makeRequest(text: text, options: options)
        let (head, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .bearer, client: httpClient, providerID: id)
        return try VoiceHTTP.speech(from: data, head: head, fallbackMimeType: "audio/mpeg")
    }
}

/// Cartesia Sonic: `POST /tts/bytes`.
public struct CartesiaTextToSpeechProvider: TextToSpeechProvider {
    public static let defaultBaseURL = VoiceHTTP.url("https://api.cartesia.ai")
    public static let defaultModel = "sonic-2"
    public static let apiVersion = "2024-06-10"

    public let id = "cartesia"
    public let displayName = "Cartesia"
    public var baseURL: URL
    public var model: String
    public var voiceID: String
    public var languageCode: String
    private let auth: any AuthProvider
    private let httpClient: any HTTPClient

    public init(
        auth: any AuthProvider,
        voiceID: String,
        model: String = Self.defaultModel,
        languageCode: String = "en",
        baseURL: URL = Self.defaultBaseURL,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.auth = auth
        self.voiceID = voiceID
        self.model = model
        self.languageCode = languageCode
        self.baseURL = baseURL
        self.httpClient = httpClient
    }

    public func makeRequest(text: String, options: SpeechOptions) throws -> URLRequest {
        let input = try VoiceHTTP.requireText(text)
        let voice = (options.voiceID ?? voiceID).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !voice.isEmpty else {
            throw ChatError(.notConfigured, diagnostic: "Cartesia voice ID is missing")
        }
        let body: JSONValue = [
            "model_id": .string(model),
            "transcript": .string(input),
            "voice": ["mode": "id", "id": .string(voice)],
            "output_format": ["container": "mp3", "sample_rate": 44_100, "bit_rate": 128_000],
            "language": .string(options.languageCode ?? languageCode)
        ]
        return URLRequest.jsonPost(
            url: baseURL.appendingEndpointPath("tts/bytes"),
            body: VoiceHTTP.encode(body),
            accept: "audio/mpeg",
            headers: ["Cartesia-Version": Self.apiVersion]
        )
    }

    public func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        let request = try makeRequest(text: text, options: options)
        let (head, data) = try await VoiceHTTP.send(request, auth: auth, scheme: .cartesia, client: httpClient, providerID: id)
        return try VoiceHTTP.speech(from: data, head: head, fallbackMimeType: "audio/mpeg")
    }
}

extension TextToSpeechProvider where Self == ElevenLabsTextToSpeechProvider {
    public static func elevenLabs(auth: any AuthProvider, voiceID: String, model: String = ElevenLabsTextToSpeechProvider.defaultModel, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        ElevenLabsTextToSpeechProvider(auth: auth, voiceID: voiceID, model: model, httpClient: httpClient)
    }
}

extension TextToSpeechProvider where Self == GroqTextToSpeechProvider {
    public static func groq(auth: any AuthProvider, model: String = GroqTextToSpeechProvider.defaultModel, voice: String = GroqTextToSpeechProvider.defaultVoice, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        GroqTextToSpeechProvider(auth: auth, model: model, voice: voice, httpClient: httpClient)
    }
}

extension TextToSpeechProvider where Self == OpenAITextToSpeechProvider {
    public static func openAI(auth: any AuthProvider, model: String = OpenAITextToSpeechProvider.defaultModel, voice: String = OpenAITextToSpeechProvider.defaultVoice, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        OpenAITextToSpeechProvider(auth: auth, model: model, voice: voice, httpClient: httpClient)
    }
}

extension TextToSpeechProvider where Self == CartesiaTextToSpeechProvider {
    public static func cartesia(auth: any AuthProvider, voiceID: String, model: String = CartesiaTextToSpeechProvider.defaultModel, httpClient: any HTTPClient = URLSessionHTTPClient()) -> Self {
        CartesiaTextToSpeechProvider(auth: auth, voiceID: voiceID, model: model, httpClient: httpClient)
    }
}
