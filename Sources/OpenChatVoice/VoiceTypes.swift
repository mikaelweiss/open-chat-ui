import Foundation
import OpenChatModels

/// Recorded audio handed to a speech-to-text provider.
public struct AudioInput: Sendable, Hashable {
    public var data: Data
    public var filename: String
    public var mimeType: String

    public init(data: Data, filename: String = "audio.m4a", mimeType: String = "audio/mp4") {
        self.data = data
        self.filename = filename
        self.mimeType = mimeType
    }

    /// File extension taken from the filename, falling back to the MIME type.
    public var fileExtension: String {
        if let dot = filename.lastIndex(of: "."), dot != filename.startIndex {
            let ext = filename[filename.index(after: dot)...]
            if !ext.isEmpty, ext.allSatisfy({ $0.isLetter || $0.isNumber }) { return ext.lowercased() }
        }
        switch mimeType.lowercased() {
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/webm": return "webm"
        case "audio/ogg": return "ogg"
        case "audio/flac": return "flac"
        case "audio/aac": return "aac"
        default: return "m4a"
        }
    }
}

public struct TranscriptionOptions: Sendable, Hashable {
    /// BCP 47 or ISO 639-1 language code, for example "en" or "en-US". `nil` lets the provider detect it.
    public var languageCode: String?
    /// Vocabulary or context hint, for providers that accept one.
    public var prompt: String?

    public init(languageCode: String? = nil, prompt: String? = nil) {
        self.languageCode = languageCode
        self.prompt = prompt
    }
}

public struct Transcription: Sendable, Hashable {
    public var text: String
    public var languageCode: String?
    public var durationSeconds: Double?

    public init(text: String, languageCode: String? = nil, durationSeconds: Double? = nil) {
        self.text = text
        self.languageCode = languageCode
        self.durationSeconds = durationSeconds
    }
}

public struct SpeechOptions: Sendable, Hashable {
    /// Overrides the provider's default voice.
    public var voiceID: String?
    /// Playback speed multiplier where 1 is normal speed.
    public var speed: Double?
    /// Style guidance, for providers that accept it.
    public var instructions: String?
    public var languageCode: String?

    public init(voiceID: String? = nil, speed: Double? = nil, instructions: String? = nil, languageCode: String? = nil) {
        self.voiceID = voiceID
        self.speed = speed
        self.instructions = instructions
        self.languageCode = languageCode
    }
}

/// Encoded audio returned by a text-to-speech provider.
public struct SynthesizedSpeech: Sendable, Hashable {
    public var data: Data
    public var mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

/// Turns recorded audio into text. Independent of `TextToSpeechProvider`, so the two can be mixed freely.
public protocol SpeechToTextProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription
}

extension SpeechToTextProvider {
    public func transcribe(_ audio: AudioInput) async throws -> Transcription {
        try await transcribe(audio, options: TranscriptionOptions())
    }
}

/// Turns text into encoded audio. Independent of `SpeechToTextProvider`.
public protocol TextToSpeechProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    func synthesize(_ text: String, options: SpeechOptions) async throws -> SynthesizedSpeech
}

extension TextToSpeechProvider {
    public func synthesize(_ text: String) async throws -> SynthesizedSpeech {
        try await synthesize(text, options: SpeechOptions())
    }
}

/// A text-to-speech provider that speaks through the system instead of returning audio bytes.
///
/// `VoiceController` prefers `speak` over `synthesize` for these providers.
public protocol SystemSpeechPlaying: TextToSpeechProvider {
    /// Speaks the text and returns when speech finishes or is stopped.
    @MainActor func speak(_ text: String, options: SpeechOptions) async throws
    @MainActor func stopSpeaking()
}
