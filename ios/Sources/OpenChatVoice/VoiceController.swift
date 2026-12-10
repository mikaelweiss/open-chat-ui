import Foundation
import Observation
import OpenChatModels

/// Drives dictation and Read Aloud for the UI. Views observe `state` and send it simple calls.
@MainActor
@Observable
public final class VoiceController {
    public enum State: Sendable, Hashable {
        case idle
        case recording
        case transcribing
        case speaking(messageID: String?)
        /// Plain-language message safe to show in the UI.
        case failed(message: String)
    }

    public private(set) var state: State = .idle
    public var configuration: AudioConfiguration

    @ObservationIgnored private let player: any AudioPlaying
    @ObservationIgnored private let recorder: any AudioRecording
    @ObservationIgnored private var speechGeneration = 0
    @ObservationIgnored private var activeSystemSpeech: (any SystemSpeechPlaying)?
    @ObservationIgnored private let log = OpenChatLog(category: "Voice.Controller")

    public init(configuration: AudioConfiguration, player: (any AudioPlaying)? = nil, recorder: (any AudioRecording)? = nil) {
        self.configuration = configuration
        self.player = player ?? SystemAudioPlayer()
        self.recorder = recorder ?? SystemAudioRecorder()
    }

    /// Microphone loudness from 0 to 1 while recording.
    public var inputLevel: Double {
        recorder.inputLevel
    }

    public var isRecording: Bool {
        state == .recording
    }

    public var isSpeaking: Bool {
        if case .speaking = state { return true }
        return false
    }

    /// The message currently being read aloud, if any.
    public var speakingMessageID: String? {
        if case .speaking(let messageID) = state { return messageID }
        return nil
    }

    public func clearError() {
        if case .failed = state { state = .idle }
    }

    // MARK: Dictation

    public func startRecording() async {
        stopSpeaking()
        do {
            try await recorder.start()
            state = .recording
        } catch {
            fail(error)
        }
    }

    /// Stops recording and returns the transcript, or `nil` if nothing was heard or transcription failed.
    public func stopRecordingAndTranscribe() async -> String? {
        guard state == .recording else { return nil }
        let audio: AudioInput
        do {
            audio = try recorder.stop()
        } catch {
            fail(error)
            return nil
        }
        return await transcribe(audio)
    }

    public func cancelRecording() {
        recorder.cancel()
        if state == .recording { state = .idle }
    }

    /// Transcribes audio with the configured provider. Returns `nil` for silence or failure.
    public func transcribe(_ audio: AudioInput) async -> String? {
        state = .transcribing
        do {
            let result = try await configuration.transcription.transcribe(audio, options: configuration.transcriptionOptions)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if state == .transcribing { state = .idle }
            return text.isEmpty ? nil : text
        } catch {
            fail(error)
            return nil
        }
    }

    // MARK: Read Aloud

    /// Reads text aloud with the configured provider, replacing anything already playing.
    public func readAloud(_ text: String, messageID: String? = nil) async {
        stopSpeaking()
        speechGeneration += 1
        let generation = speechGeneration
        state = .speaking(messageID: messageID)
        let provider = configuration.readAloud
        let options = configuration.speechOptions
        do {
            if let system = provider as? any SystemSpeechPlaying {
                activeSystemSpeech = system
                try await system.speak(text, options: options)
            } else {
                let speech = try await provider.synthesize(text, options: options)
                guard generation == speechGeneration else { return }
                try await player.play(speech)
            }
            if generation == speechGeneration {
                activeSystemSpeech = nil
                state = .idle
            }
        } catch {
            guard generation == speechGeneration else { return }
            activeSystemSpeech = nil
            fail(error)
        }
    }

    public func stopSpeaking() {
        guard isSpeaking else { return }
        speechGeneration += 1
        player.stop()
        activeSystemSpeech?.stopSpeaking()
        activeSystemSpeech = nil
        state = .idle
    }

    private func fail(_ error: any Error) {
        let chatError = ChatError.wrap(error)
        if chatError.kind == .cancelled {
            state = .idle
            return
        }
        log.error("Voice failed: \(chatError.diagnosticMessage)")
        state = .failed(message: chatError.userMessage)
    }
}
