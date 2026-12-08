import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import OpenChatModels
import OpenChatTransports
@testable import OpenChatVoice

@Suite("Text-to-speech providers")
struct TextToSpeechProviderTests {
    @Test func elevenLabsRequestTargetsVoiceWithOutputFormat() async throws {
        let provider = ElevenLabsTextToSpeechProvider(auth: ChatAuth.apiKey("k"), voiceID: "21m00Tcm4TlvDq8ikWAM")
        let request = try provider.makeRequest(text: "  Hello  ", options: SpeechOptions())
        let signed = try await authorized(request, key: "k", scheme: .elevenLabs)

        #expect(request.url?.absoluteString == "https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM?output_format=mp3_44100_128")
        #expect(request.httpMethod == "POST")
        #expect(request.header("Accept") == "audio/mpeg")
        #expect(request.header("Content-Type") == "application/json")
        #expect(signed.header("xi-api-key") == "k")
        #expect(request.jsonBody == ["text": "Hello", "model_id": "eleven_multilingual_v2"])
    }

    @Test func elevenLabsEscapesVoiceIDSoItCannotChangeThePath() throws {
        let provider = ElevenLabsTextToSpeechProvider(auth: ChatAuth.none, voiceID: "../admin?x=1")
        let request = try provider.makeRequest(text: "Hi", options: SpeechOptions())
        let url = try #require(request.url)
        #expect(url.path().hasPrefix("/v1/text-to-speech/"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) == ["output_format"])
        #expect(!url.absoluteString.contains("?x=1"))
    }

    @Test func elevenLabsRequiresAVoice() {
        let provider = ElevenLabsTextToSpeechProvider(auth: ChatAuth.none, voiceID: " ")
        #expect(throws: ChatError.self) { _ = try provider.makeRequest(text: "Hi", options: SpeechOptions()) }
    }

    @Test func groqRequestUsesOrpheusAndTroy() async throws {
        let provider = GroqTextToSpeechProvider(auth: ChatAuth.apiKey("g"))
        let request = try provider.makeRequest(text: "Hello", options: SpeechOptions())
        let signed = try await authorized(request, key: "g", scheme: .bearer)

        #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/audio/speech")
        #expect(signed.header("Authorization") == "Bearer g")
        #expect(request.jsonBody == [
            "model": "canopylabs/orpheus-v1-english",
            "voice": "troy",
            "input": "Hello",
            "response_format": "wav"
        ])
    }

    @Test func openAIRequestUsesMiniTTSAndForwardsInstructions() throws {
        let provider = OpenAITextToSpeechProvider(auth: ChatAuth.apiKey("o"))
        let request = try provider.makeRequest(text: "Hello", options: SpeechOptions(voiceID: "verse", instructions: "Speak calmly."))
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/audio/speech")
        #expect(request.jsonBody == [
            "model": "gpt-4o-mini-tts",
            "voice": "verse",
            "input": "Hello",
            "response_format": "mp3",
            "instructions": "Speak calmly."
        ])
    }

    @Test func openAIDefaultsToAlloyWithoutInstructions() throws {
        let provider = OpenAITextToSpeechProvider(auth: ChatAuth.apiKey("o"))
        let body = try #require(try provider.makeRequest(text: "Hi", options: SpeechOptions()).jsonBody)
        #expect(body["voice"] == "alloy")
        #expect(body["instructions"] == nil)
    }

    @Test func cartesiaRequestUsesSonic2VersionHeaderAndAPIKey() async throws {
        let provider = CartesiaTextToSpeechProvider(auth: ChatAuth.apiKey("c"), voiceID: "voice-1")
        let request = try provider.makeRequest(text: "Hello", options: SpeechOptions())
        let signed = try await authorized(request, key: "c", scheme: .cartesia)

        #expect(request.url?.absoluteString == "https://api.cartesia.ai/tts/bytes")
        #expect(request.header("Cartesia-Version") == "2024-06-10")
        #expect(signed.header("X-API-Key") == "c")
        #expect(request.jsonBody == [
            "model_id": "sonic-2",
            "transcript": "Hello",
            "voice": ["mode": "id", "id": "voice-1"],
            "output_format": ["container": "mp3", "sample_rate": 44_100, "bit_rate": 128_000],
            "language": "en"
        ])
    }

    @Test func blankTextIsRejectedBeforeAnyNetworkCall() async {
        let client = MockHTTPClient(response: MockHTTPResponse(body: Data([1])))
        let provider = OpenAITextToSpeechProvider(auth: ChatAuth.apiKey("o"), httpClient: client)
        await #expect(throws: ChatError.self) { _ = try await provider.synthesize(" \n ") }
        #expect(client.requests.isEmpty)
    }

    @Test func synthesizeReturnsAudioBytesAndResponseMimeType() async throws {
        let audio = Data([0x52, 0x49, 0x46, 0x46])
        let client = MockHTTPClient(response: MockHTTPResponse(headers: ["Content-Type": "audio/wav"], body: audio))
        let provider = GroqTextToSpeechProvider(auth: ChatAuth.apiKey("g"), httpClient: client)
        let speech = try await provider.synthesize("Hello")
        #expect(speech == SynthesizedSpeech(data: audio, mimeType: "audio/wav"))
        #expect(client.requests.first?.header("Authorization") == "Bearer g")
    }

    @Test func emptyAudioIsAnInvalidResponse() async {
        let client = MockHTTPClient(response: MockHTTPResponse(headers: ["Content-Type": "audio/mpeg"], body: Data()))
        let provider = CartesiaTextToSpeechProvider(auth: ChatAuth.apiKey("c"), voiceID: "v", httpClient: client)
        do {
            _ = try await provider.synthesize("Hello")
            Issue.record("Expected an error")
        } catch {
            #expect((error as? ChatError)?.kind == .invalidResponse)
        }
    }

    @Test func jsonBodyOnSuccessIsNotTreatedAsAudio() async {
        let client = MockHTTPClient(response: MockHTTPResponse(headers: ["Content-Type": "application/json"], text: #"{"detail":"queued"}"#))
        let provider = ElevenLabsTextToSpeechProvider(auth: ChatAuth.apiKey("k"), voiceID: "v", httpClient: client)
        do {
            _ = try await provider.synthesize("Hello")
            Issue.record("Expected an error")
        } catch {
            #expect((error as? ChatError)?.kind == .invalidResponse)
        }
    }

    @Test func unauthorizedResponseUsesPlainCopy() async {
        let client = MockHTTPClient(response: MockHTTPResponse(status: 401, text: #"{"detail":{"status":"invalid_api_key"}}"#))
        let provider = ElevenLabsTextToSpeechProvider(auth: ChatAuth.apiKey("bad"), voiceID: "v", httpClient: client)
        do {
            _ = try await provider.synthesize("Hello")
            Issue.record("Expected an error")
        } catch let error as ChatError {
            #expect(error.kind == .unauthorized)
            #expect(!error.userMessage.contains("401"))
            #expect(!error.userMessage.contains("invalid_api_key"))
        } catch {
            Issue.record("Expected ChatError, got \(error)")
        }
    }
}
