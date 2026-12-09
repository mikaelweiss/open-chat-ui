import Foundation
import OpenChatModels
import OpenChatTransports

/// Pairs any speech-to-text provider with any text-to-speech provider.
///
/// ```swift
/// AudioConfiguration(
///     transcription: .elevenLabs(auth: .apiKey(elevenLabsKey)),
///     readAloud: .groq(auth: .apiKey(groqKey))
/// )
/// ```
public struct AudioConfiguration: Sendable {
    public var transcription: any SpeechToTextProvider
    public var readAloud: any TextToSpeechProvider
    public var transcriptionOptions: TranscriptionOptions
    public var speechOptions: SpeechOptions

    public init(
        transcription: some SpeechToTextProvider,
        readAloud: some TextToSpeechProvider,
        transcriptionOptions: TranscriptionOptions = TranscriptionOptions(),
        speechOptions: SpeechOptions = SpeechOptions()
    ) {
        self.transcription = transcription
        self.readAloud = readAloud
        self.transcriptionOptions = transcriptionOptions
        self.speechOptions = speechOptions
    }

    /// Apple on-device transcription and speech. Needs no API keys.
    public static var onDevice: AudioConfiguration {
        AudioConfiguration(transcription: AppleSpeechToTextProvider(), readAloud: AppleTextToSpeechProvider())
    }
}

public enum LiveVoiceEvent: Sendable, Hashable {
    case userStartedSpeaking
    case userTranscriptDelta(String)
    case assistantTranscriptDelta(String)
    case assistantAudio(Data, mimeType: String)
    case toolCall(ToolCallItem)
    case ended
}

public struct LiveVoiceSessionConfiguration: Sendable, Hashable {
    public var model: String
    public var instructions: String?
    public var voiceID: String?
    public var tools: [ChatToolDefinition]

    public init(model: String, instructions: String? = nil, voiceID: String? = nil, tools: [ChatToolDefinition] = []) {
        self.model = model
        self.instructions = instructions
        self.voiceID = voiceID
        self.tools = tools
    }
}

/// Hook for realtime, full-duplex voice mode. No built-in implementation ships in this module.
public protocol LiveVoiceSessionProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    /// Opens a session and returns its events. The stream finishes after `.ended` or on failure.
    func start(_ configuration: LiveVoiceSessionConfiguration) async throws -> AsyncThrowingStream<LiveVoiceEvent, any Error>
    /// Sends a chunk of microphone audio.
    func sendAudio(_ chunk: Data) async throws
    func stop() async
}
