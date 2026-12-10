import Foundation
import Testing
import OpenChatModels
import OpenChatTransports
@testable import OpenChatVoice

@Suite("Audio configuration")
struct AudioConfigurationTests {
    @Test func mixesElevenLabsDictationWithGroqReadAloud() {
        let configuration = AudioConfiguration(
            transcription: .elevenLabs(auth: ChatAuth.apiKey("eleven")),
            readAloud: .groq(auth: ChatAuth.apiKey("groq"))
        )
        #expect(configuration.transcription is ElevenLabsSpeechToTextProvider)
        #expect(configuration.readAloud is GroqTextToSpeechProvider)
        #expect(configuration.transcription.id == "elevenlabs")
        #expect(configuration.readAloud.id == "groq")
    }

    @Test func mixesAppleDictationWithElevenLabsReadAloud() {
        let configuration = AudioConfiguration(
            transcription: .apple(),
            readAloud: .elevenLabs(auth: ChatAuth.apiKey("k"), voiceID: "voice")
        )
        #expect(configuration.transcription is AppleSpeechToTextProvider)
        #expect(configuration.readAloud is ElevenLabsTextToSpeechProvider)
    }

    @Test func swappingOneSideLeavesTheOtherUntouched() {
        var configuration = AudioConfiguration(
            transcription: .deepgram(auth: ChatAuth.apiKey("d")),
            readAloud: .cartesia(auth: ChatAuth.apiKey("c"), voiceID: "v")
        )
        configuration.readAloud = OpenAITextToSpeechProvider(auth: ChatAuth.apiKey("o"))
        #expect(configuration.transcription is DeepgramSpeechToTextProvider)
        #expect(configuration.readAloud.id == "openai")
    }

    @Test func onDeviceUsesAppleForBothSides() {
        let configuration = AudioConfiguration.onDevice
        #expect(configuration.transcription is AppleSpeechToTextProvider)
        #expect(configuration.readAloud is AppleTextToSpeechProvider)
        #expect(configuration.readAloud is any SystemSpeechPlaying)
    }

    @Test func remoteProvidersAreNotSystemSpeech() {
        let provider: any TextToSpeechProvider = OpenAITextToSpeechProvider(auth: ChatAuth.apiKey("o"))
        #expect(!(provider is any SystemSpeechPlaying))
    }
}

@MainActor
@Suite("VoiceController")
struct VoiceControllerTests {
    private func makeController(
        transcript: Result<String, ChatError> = .success("Hello"),
        speech: Result<Data, ChatError> = .success(Data([1, 2, 3]))
    ) -> (VoiceController, FakePlayer, FakeRecorder) {
        let player = FakePlayer()
        let recorder = FakeRecorder()
        let configuration = AudioConfiguration(
            transcription: FakeSpeechToText(result: transcript),
            readAloud: FakeTextToSpeech(result: speech)
        )
        let controller = VoiceController(configuration: configuration, player: player, recorder: recorder)
        player.controller = controller
        return (controller, player, recorder)
    }

    @Test func transcribeTrimsTextAndReturnsToIdle() async {
        let (controller, _, _) = makeController(transcript: .success("  Book a table \n"))
        let text = await controller.transcribe(sampleAudio)
        #expect(text == "Book a table")
        #expect(controller.state == .idle)
    }

    @Test func silenceReturnsNilWithoutAnError() async {
        let (controller, _, _) = makeController(transcript: .success("   "))
        #expect(await controller.transcribe(sampleAudio) == nil)
        #expect(controller.state == .idle)
    }

    @Test func transcriptionFailureShowsOnlyPlainCopy() async {
        let failure = ChatError.http(status: 429, body: "rate limit at https://api.example.com")
        let (controller, _, _) = makeController(transcript: .failure(failure))
        #expect(await controller.transcribe(sampleAudio) == nil)
        #expect(controller.state == .failed(message: failure.userMessage))
        if case .failed(let message) = controller.state {
            #expect(!message.contains("429"))
            #expect(!message.contains("https"))
        }
        controller.clearError()
        #expect(controller.state == .idle)
    }

    @Test func cancellationIsNotReportedAsFailure() async {
        let (controller, _, _) = makeController(transcript: .failure(ChatError(.cancelled)))
        #expect(await controller.transcribe(sampleAudio) == nil)
        #expect(controller.state == .idle)
    }

    @Test func recordThenTranscribe() async {
        let (controller, _, recorder) = makeController()
        await controller.startRecording()
        #expect(controller.state == .recording)
        #expect(recorder.isRecording)
        let text = await controller.stopRecordingAndTranscribe()
        #expect(text == "Hello")
        #expect(!recorder.isRecording)
        #expect(controller.state == .idle)
    }

    @Test func microphoneDenialShowsPermissionCopy() async {
        let (controller, _, recorder) = makeController()
        recorder.startError = ChatError(.permissionDenied, diagnostic: "denied")
        await controller.startRecording()
        #expect(controller.state == .failed(message: ChatError(.permissionDenied).userMessage))
    }

    @Test func stopWithoutRecordingDoesNothing() async {
        let (controller, _, _) = makeController()
        #expect(await controller.stopRecordingAndTranscribe() == nil)
        #expect(controller.state == .idle)
    }

    @Test func cancelRecordingDiscardsAudio() async {
        let (controller, _, recorder) = makeController()
        await controller.startRecording()
        controller.cancelRecording()
        #expect(recorder.cancelled)
        #expect(controller.state == .idle)
    }

    @Test func readAloudPlaysSynthesizedAudioWhileSpeaking() async {
        let (controller, player, _) = makeController()
        await controller.readAloud("Hello", messageID: "m1")
        #expect(player.played.count == 1)
        #expect(player.stateDuringPlay == .speaking(messageID: "m1"))
        #expect(controller.state == .idle)
    }

    @Test func readAloudFailureShowsPlainCopy() async {
        let (controller, player, _) = makeController(speech: .failure(ChatError(.invalidResponse, diagnostic: "empty body")))
        await controller.readAloud("Hello", messageID: "m1")
        #expect(player.played.isEmpty)
        #expect(controller.state == .failed(message: ChatError(.invalidResponse).userMessage))
    }

    @Test func stopSpeakingInterruptsPlaybackAndStaysIdle() async {
        let player = SuspendingPlayer()
        let controller = VoiceController(
            configuration: AudioConfiguration(transcription: FakeSpeechToText(result: .success("")), readAloud: FakeTextToSpeech()),
            player: player,
            recorder: FakeRecorder()
        )
        controller.stopSpeaking()
        #expect(player.stopCount == 0, "Stopping while idle should not touch the player")

        let reading = Task { await controller.readAloud("Hello", messageID: "m1") }
        while !player.isPlaying { await Task.yield() }
        #expect(controller.speakingMessageID == "m1")

        controller.stopSpeaking()
        await reading.value
        #expect(player.stopCount == 1)
        #expect(controller.state == .idle)
    }

    @Test func newReadAloudReplacesTheCurrentOne() async {
        let player = SuspendingPlayer()
        let controller = VoiceController(
            configuration: AudioConfiguration(transcription: FakeSpeechToText(result: .success("")), readAloud: FakeTextToSpeech()),
            player: player,
            recorder: FakeRecorder()
        )
        let first = Task { await controller.readAloud("One", messageID: "m1") }
        while !player.isPlaying { await Task.yield() }
        let second = Task { await controller.readAloud("Two", messageID: "m2") }
        await first.value
        while controller.speakingMessageID != "m2" || !player.isPlaying { await Task.yield() }
        player.finishCurrent()
        await second.value
        #expect(controller.state == .idle)
    }

    @Test func providersCanBeSwappedAtRuntime() async {
        let (controller, _, _) = makeController(transcript: .success("first"))
        #expect(await controller.transcribe(sampleAudio) == "first")
        controller.configuration.transcription = FakeSpeechToText(result: .success("second"))
        #expect(await controller.transcribe(sampleAudio) == "second")
    }
}

#if canImport(AVFoundation)
@Suite("Microphone level")
struct MicrophoneLevelTests {
    @Test("Average power maps to 0...1 with -50 dB and below as silence", arguments: [
        (-160.0, 0.0), (-50.0, 0.0), (-25.0, 0.5), (0.0, 1.0), (6.0, 1.0)
    ])
    func normalizedLevel(decibels: Double, expected: Double) {
        #expect(SystemAudioRecorder.normalizedLevel(decibels: decibels) == expected)
    }
}
#endif
