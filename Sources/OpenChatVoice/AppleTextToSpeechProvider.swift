import Foundation
import OpenChatModels
#if canImport(AVFoundation)
import AVFoundation
#endif

#if canImport(AVFoundation)

/// On-device speech through `AVSpeechSynthesizer`. Speaks directly instead of returning audio bytes.
public struct AppleTextToSpeechProvider: SystemSpeechPlaying {
    public let id = "apple"
    public let displayName = "Apple On-Device"
    /// A specific `AVSpeechSynthesisVoice` identifier. Takes priority over `languageCode`.
    public var voiceIdentifier: String?
    public var languageCode: String?

    public init(voiceIdentifier: String? = nil, languageCode: String? = nil) {
        self.voiceIdentifier = voiceIdentifier
        self.languageCode = languageCode
    }

    /// Apple speech plays through the system and can't be exported as a file here.
    public func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        throw ChatError(.unsupportedEndpoint, diagnostic: "AppleTextToSpeechProvider speaks directly; call speak(_:options:)")
    }

    @MainActor
    public func speak(_ text: String, options: SpeechOptions) async throws {
        let input = try VoiceHTTP.requireText(text)
        var voice: AVSpeechSynthesisVoice?
        if let identifier = options.voiceID ?? voiceIdentifier {
            voice = AVSpeechSynthesisVoice(identifier: identifier)
        }
        if voice == nil, let language = options.languageCode ?? languageCode {
            voice = AVSpeechSynthesisVoice(language: language)
        }
        let speed = Float(options.speed ?? 1)
        let rate = min(max(AVSpeechUtteranceDefaultSpeechRate * speed, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        await AppleSpeechEngine.shared.speak(input, voice: voice, rate: rate)
    }

    @MainActor
    public func stopSpeaking() {
        AppleSpeechEngine.shared.stop()
    }
}

@MainActor
final class AppleSpeechEngine: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = AppleSpeechEngine()

    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?
    private var currentUtterance: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float) async {
        stop()
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            OpenChatLog(category: "Voice.AppleSpeech").error("Audio session setup failed: \(error)")
        }
        #endif
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        currentUtterance = ObjectIdentifier(utterance)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.continuation = continuation
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        finish(nil)
    }

    private func finish(_ utterance: ObjectIdentifier?) {
        if let utterance, utterance != currentUtterance { return }
        currentUtterance = nil
        let pending = continuation
        continuation = nil
        pending?.resume()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in self.finish(identifier) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in self.finish(identifier) }
    }
}

#else

/// On-device speech is unavailable on this platform. Calls report that clearly.
public struct AppleTextToSpeechProvider: SystemSpeechPlaying {
    public let id = "apple"
    public let displayName = "Apple On-Device"
    public var voiceIdentifier: String?
    public var languageCode: String?

    public init(voiceIdentifier: String? = nil, languageCode: String? = nil) {
        self.voiceIdentifier = voiceIdentifier
        self.languageCode = languageCode
    }

    public func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech {
        throw ChatError(.notConfigured, diagnostic: "AVFoundation is unavailable on this platform")
    }

    @MainActor
    public func speak(_ text: String, options: SpeechOptions) async throws {
        throw ChatError(.notConfigured, diagnostic: "AVFoundation is unavailable on this platform")
    }

    @MainActor
    public func stopSpeaking() {}
}

#endif

extension TextToSpeechProvider where Self == AppleTextToSpeechProvider {
    public static func apple(voiceIdentifier: String? = nil, languageCode: String? = nil) -> Self {
        AppleTextToSpeechProvider(voiceIdentifier: voiceIdentifier, languageCode: languageCode)
    }
}
