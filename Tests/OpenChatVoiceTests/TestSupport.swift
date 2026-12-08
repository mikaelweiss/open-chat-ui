import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels
import OpenChatTransports
@testable import OpenChatVoice

let sampleAudio = AudioInput(data: Data([0x00, 0x01, 0x02, 0xFF]), filename: "clip.m4a", mimeType: "audio/mp4")

extension URLRequest {
    func header(_ name: String) -> String? {
        value(forHTTPHeaderField: name)
    }

    var bodyText: String {
        String(decoding: httpBody ?? Data(), as: UTF8.self)
    }
}

/// Authorizes the request the same way providers do before sending.
func authorized(_ request: URLRequest, key: String = "test-key", scheme: AuthScheme) async throws -> URLRequest {
    try await ChatAuth.apiKey(key).authorize(request, scheme: scheme)
}

func multipartFieldValue(_ body: String, name: String) -> String? {
    let marker = "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n"
    guard let start = body.range(of: marker) else { return nil }
    let rest = body[start.upperBound...]
    guard let end = rest.range(of: "\r\n") else { return nil }
    return String(rest[..<end.lowerBound])
}

struct FakeSpeechToText: SpeechToTextProvider {
    var id = "fake-stt"
    var displayName = "Fake"
    var result: Result<String, ChatError>

    func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        switch result {
        case .success(let text): return Transcription(text: text)
        case .failure(let error): throw error
        }
    }
}

struct FakeTextToSpeech: TextToSpeechProvider {
    var id = "fake-tts"
    var displayName = "Fake"
    var result: Result<Data, ChatError> = .success(Data([1, 2, 3]))

    func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        switch result {
        case .success(let data): return SynthesizedSpeech(data: data, mimeType: "audio/mpeg")
        case .failure(let error): throw error
        }
    }
}

@MainActor
final class FakePlayer: AudioPlaying {
    var played: [SynthesizedSpeech] = []
    var stopCount = 0
    var stateDuringPlay: VoiceController.State?
    weak var controller: VoiceController?

    func play(_ speech: SynthesizedSpeech) async throws {
        played.append(speech)
        stateDuringPlay = controller?.state
    }

    func stop() {
        stopCount += 1
    }
}

/// Holds playback open until stopped or finished, like a real player.
@MainActor
final class SuspendingPlayer: AudioPlaying {
    private var continuation: CheckedContinuation<Void, Never>?
    var stopCount = 0

    var isPlaying: Bool { continuation != nil }

    func play(_ speech: SynthesizedSpeech) async throws {
        await withCheckedContinuation { self.continuation = $0 }
    }

    func stop() {
        stopCount += 1
        finishCurrent()
    }

    func finishCurrent() {
        let pending = continuation
        continuation = nil
        pending?.resume()
    }
}

@MainActor
final class FakeRecorder: AudioRecording {
    var startError: ChatError?
    var isRecording = false
    var cancelled = false

    func start() async throws {
        if let startError { throw startError }
        isRecording = true
    }

    func stop() throws -> AudioInput {
        isRecording = false
        return sampleAudio
    }

    func cancel() {
        isRecording = false
        cancelled = true
    }
}
