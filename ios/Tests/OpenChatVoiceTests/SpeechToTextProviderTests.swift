import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
import OpenChatTransports
@testable import OpenChatVoice

@Suite("Speech-to-text providers")
struct SpeechToTextProviderTests {
    // MARK: ElevenLabs

    @Test func elevenLabsRequestUsesScribeV2AndXiAPIKey() async throws {
        let provider = ElevenLabsSpeechToTextProvider(auth: ChatAuth.apiKey("k"))
        let request = try provider.makeRequest(audio: sampleAudio, options: TranscriptionOptions(languageCode: "en"), boundary: "B")
        let signed = try await authorized(request, key: "k", scheme: .elevenLabs)

        #expect(request.url?.absoluteString == "https://api.elevenlabs.io/v1/speech-to-text")
        #expect(request.httpMethod == "POST")
        #expect(request.header("Content-Type") == "multipart/form-data; boundary=B")
        #expect(signed.header("xi-api-key") == "k")
        #expect(signed.header("Authorization") == nil)
        #expect(multipartFieldValue(request.bodyText, name: "model_id") == "scribe_v2")
        #expect(multipartFieldValue(request.bodyText, name: "language_code") == "en")
        #expect(request.bodyText.contains("name=\"file\"; filename=\"clip.m4a\""))
        #expect(request.httpBody.map { $0.range(of: sampleAudio.data) != nil } == true)
    }

    @Test func elevenLabsOmitsLanguageWhenNotGiven() throws {
        let provider = ElevenLabsSpeechToTextProvider(auth: ChatAuth.none)
        let request = try provider.makeRequest(audio: sampleAudio, options: TranscriptionOptions(), boundary: "B")
        #expect(multipartFieldValue(request.bodyText, name: "language_code") == nil)
    }

    @Test func elevenLabsParsesTextAndLanguage() throws {
        let data = Data(#"{"language_code":"en","language_probability":0.98,"text":"Hello there","words":[]}"#.utf8)
        let result = try ElevenLabsSpeechToTextProvider.parseResponse(data)
        #expect(result == Transcription(text: "Hello there", languageCode: "en"))
    }

    // MARK: OpenAI-compatible

    @Test func groqRequestDefaultsToWhisperLargeV3Turbo() async throws {
        let provider = GroqSpeechToTextProvider(auth: ChatAuth.apiKey("g"))
        let request = try provider.makeRequest(audio: sampleAudio, options: TranscriptionOptions(languageCode: "en-US", prompt: "OpenChat"), boundary: "B")
        let signed = try await authorized(request, key: "g", scheme: .bearer)

        #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/audio/transcriptions")
        #expect(signed.header("Authorization") == "Bearer g")
        #expect(multipartFieldValue(request.bodyText, name: "model") == "whisper-large-v3-turbo")
        #expect(multipartFieldValue(request.bodyText, name: "response_format") == "json")
        #expect(multipartFieldValue(request.bodyText, name: "language") == "en")
        #expect(multipartFieldValue(request.bodyText, name: "prompt") == "OpenChat")
    }

    @Test func openAIRequestDefaultsToGPT4oTranscribe() throws {
        let provider = OpenAISpeechToTextProvider(auth: ChatAuth.apiKey("o"))
        let request = try provider.makeRequest(audio: sampleAudio, options: TranscriptionOptions(), boundary: "B")
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/audio/transcriptions")
        #expect(multipartFieldValue(request.bodyText, name: "model") == "gpt-4o-transcribe")
        #expect(multipartFieldValue(request.bodyText, name: "language") == nil)
    }

    @Test func customBaseURLAndModelAreHonored() throws {
        let provider = OpenAISpeechToTextProvider(auth: ChatAuth.none, model: "whisper-1", baseURL: URL(string: "https://proxy.example.com/v1/")!)
        let request = try provider.makeRequest(audio: sampleAudio, options: TranscriptionOptions(), boundary: "B")
        #expect(request.url?.absoluteString == "https://proxy.example.com/v1/audio/transcriptions")
        #expect(multipartFieldValue(request.bodyText, name: "model") == "whisper-1")
    }

    @Test func openAICompatibleParserReadsText() throws {
        let result = try GroqSpeechToTextProvider.parseResponse(Data(#"{"text":" Hi. ","x_groq":{"id":"req_1"}}"#.utf8))
        #expect(result.text == " Hi. ")
    }

    @Test func silenceIsAValidEmptyTranscript() throws {
        let result = try OpenAISpeechToTextProvider.parseResponse(Data(#"{"text":""}"#.utf8))
        #expect(result.text.isEmpty)
    }

    // MARK: Deepgram

    @Test func deepgramSendsRawAudioWithTokenAuth() async throws {
        let provider = DeepgramSpeechToTextProvider(auth: ChatAuth.apiKey("d"))
        let request = try provider.makeRequest(audio: sampleAudio, options: TranscriptionOptions(languageCode: "en"))
        let signed = try await authorized(request, key: "d", scheme: .deepgram)

        let components = try #require(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(components.host == "api.deepgram.com")
        #expect(components.path == "/v1/listen")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query == ["model": "nova-3", "smart_format": "true", "language": "en"])
        #expect(request.httpBody == sampleAudio.data)
        #expect(request.header("Content-Type") == "audio/mp4")
        #expect(signed.header("Authorization") == "Token d")
    }

    @Test func deepgramParsesTranscriptAndDuration() throws {
        let json = #"{"metadata":{"duration":3.5},"results":{"channels":[{"alternatives":[{"transcript":"Book a table","confidence":0.99}]}]}}"#
        let result = try DeepgramSpeechToTextProvider.parseResponse(Data(json.utf8))
        #expect(result.text == "Book a table")
        #expect(result.durationSeconds == 3.5)
    }

    // MARK: Malformed input

    @Test(arguments: [
        "",
        "not json",
        "[]",
        #"{"text": 42}"#,
        #"{"results":{"channels":[]}}"#,
        "\u{FFFD}\u{0000}{"
    ])
    func malformedResponsesAreInvalidResponse(_ body: String) {
        let data = Data(body.utf8)
        for parse in [ElevenLabsSpeechToTextProvider.parseResponse, GroqSpeechToTextProvider.parseResponse, OpenAISpeechToTextProvider.parseResponse, DeepgramSpeechToTextProvider.parseResponse] {
            do {
                _ = try parse(data)
                Issue.record("Expected malformed body to be rejected: \(body)")
            } catch {
                #expect((error as? ChatError)?.kind == .invalidResponse)
            }
        }
    }

    @Test func emptyAudioIsRejectedBeforeAnyNetworkCall() async {
        let client = MockHTTPClient(response: MockHTTPResponse(text: #"{"text":"x"}"#))
        let provider = GroqSpeechToTextProvider(auth: ChatAuth.apiKey("g"), httpClient: client)
        await #expect(throws: ChatError.self) {
            _ = try await provider.transcribe(AudioInput(data: Data()))
        }
        #expect(client.requests.isEmpty)
    }

    // MARK: End to end

    @Test func transcribeSendsAuthorizedRequestAndParsesResult() async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(text: #"{"text":"Remind me at five","language_code":"en"}"#))
        let provider = ElevenLabsSpeechToTextProvider(auth: ChatAuth.apiKey("secret"), httpClient: client)
        let result = try await provider.transcribe(sampleAudio)
        #expect(result.text == "Remind me at five")
        #expect(client.requests.count == 1)
        #expect(client.requests.first?.header("xi-api-key") == "secret")
    }

    @Test(arguments: [401, 429, 500])
    func httpFailuresBecomePlainLanguageErrors(status: Int) async throws {
        let client = MockHTTPClient(response: MockHTTPResponse(status: status, text: #"{"error":"https://internal.example.com/trace"}"#))
        let provider = DeepgramSpeechToTextProvider(auth: ChatAuth.apiKey("d"), httpClient: client)
        do {
            _ = try await provider.transcribe(sampleAudio)
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.httpStatus == status)
            #expect(!error.userMessage.contains(String(status)))
            #expect(!error.userMessage.contains("http"))
            #expect(error.diagnosticMessage.contains(String(status)))
        }
    }

    @Test func missingCredentialFailsAsNotConfigured() async {
        let client = MockHTTPClient(response: MockHTTPResponse(text: #"{"text":"x"}"#))
        let provider = OpenAISpeechToTextProvider(auth: ChatAuth.apiKey("  "), httpClient: client)
        do {
            _ = try await provider.transcribe(sampleAudio)
            Issue.record("Expected an error")
        } catch {
            #expect((error as? ChatError)?.kind == .notConfigured)
        }
        #expect(client.requests.isEmpty)
    }
}
