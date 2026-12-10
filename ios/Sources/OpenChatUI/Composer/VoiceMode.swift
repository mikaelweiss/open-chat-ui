import Foundation
import SwiftUI

/// Decides when someone has finished speaking from microphone levels: after they've said something,
/// a pause of `pause` seconds ends the turn. A turn also ends after `longestTurn` seconds.
struct VoiceTurnDetector: Sendable {
    var speechLevel = 0.18
    var silenceLevel = 0.08
    var pause: TimeInterval = 1.2
    var longestTurn: TimeInterval = 60

    private(set) var heardSpeech = false
    private var startedAt: Date?
    private var quietSince: Date?

    /// Feeds one level reading. Returns `true` once the turn is over.
    mutating func update(level: Double, at now: Date) -> Bool {
        if startedAt == nil { startedAt = now }
        if level >= speechLevel {
            heardSpeech = true
            quietSince = nil
        } else if level < silenceLevel {
            if heardSpeech {
                if quietSince == nil { quietSince = now }
                if let quietSince, now.timeIntervalSince(quietSince) >= pause { return true }
            }
        } else {
            quietSince = nil
        }
        if heardSpeech, let startedAt, now.timeIntervalSince(startedAt) >= longestTurn { return true }
        return false
    }
}

/// Turn-based voice mode: listen until a pause, send what was said, read the reply aloud, listen again.
/// It drives the chat through `ChatSession` commands and the host's `VoiceInteractionProvider`.
@MainActor
@Observable
final class VoiceModeController {
    enum Phase: Equatable {
        case starting
        case listening
        case transcribing
        case waitingForReply
        case speaking
        case muted
    }

    private(set) var phase: Phase = .starting
    var isMicMuted = false
    var isSpeakerOn = true {
        didSet { if !isSpeakerOn { voice.stopSpeaking() } }
    }
    let startedAt = Date()

    @ObservationIgnored private let voice: any VoiceInteractionProvider
    @ObservationIgnored private weak var session: ChatSession?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let onFailure: @MainActor (String) -> Void

    init(voice: any VoiceInteractionProvider, session: ChatSession, onFailure: @escaping @MainActor (String) -> Void) {
        self.voice = voice
        self.session = session
        self.onFailure = onFailure
    }

    var inputLevel: Double { voice.inputLevel }

    func start() {
        loop = Task { [weak self] in await self?.run() }
    }

    /// Stops listening and speaking. Returns how long the voice chat lasted.
    @discardableResult
    func end() -> TimeInterval {
        loop?.cancel()
        loop = nil
        if voice.isRecording { voice.cancelRecording() }
        voice.stopSpeaking()
        return Date().timeIntervalSince(startedAt)
    }

    private func run() async {
        while !Task.isCancelled {
            if isMicMuted {
                phase = .muted
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
            phase = .listening
            await voice.startRecording()
            guard voice.isRecording else {
                onFailure("Voice mode can't use the microphone. Check access in Settings.")
                return
            }
            var detector = VoiceTurnDetector()
            var turnEnded = false
            while !Task.isCancelled && !isMicMuted && !turnEnded {
                try? await Task.sleep(for: .milliseconds(100))
                turnEnded = detector.update(level: voice.inputLevel, at: Date())
            }
            guard !Task.isCancelled, !isMicMuted else {
                voice.cancelRecording()
                continue
            }
            phase = .transcribing
            guard let text = await voice.stopRecordingAndTranscribe()?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, let session else { continue }
            phase = .waitingForReply
            session.send(.sendMessage(text: text))
            try? await Task.sleep(for: .milliseconds(300))
            while session.isGenerating, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled else { return }
            if isSpeakerOn, let reply = session.conversation.messages.last(where: { $0.role == .assistant }), !reply.text.isEmpty {
                phase = .speaking
                await voice.readAloud(MarkdownPlainText.from(reply.text), messageID: reply.id)
                while voice.isSpeaking, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }
    }
}

/// The composer in voice mode: a large mic button in the middle, then +, the model, the speaker
/// toggle, and End.
struct VoiceModeBar<PlusMenu: View, ModelPill: View>: View {
    let controller: VoiceModeController
    let onEnd: () -> Void
    @ViewBuilder let plusMenu: () -> PlusMenu
    @ViewBuilder let modelPill: () -> ModelPill

    @Environment(\.chatTheme) private var theme

    var body: some View {
        @Bindable var controller = controller
        VStack(spacing: 18) {
            Button {
                controller.isMicMuted.toggle()
            } label: {
                micContent
                    .frame(width: 64, height: 64)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(controller.isMicMuted ? "Turn microphone on" : "Turn microphone off")

            HStack(spacing: 10) {
                plusMenu()
                modelPill()
                Spacer(minLength: 0)
                Button {
                    controller.isSpeakerOn.toggle()
                } label: {
                    Image(systemName: controller.isSpeakerOn ? "speaker.wave.2" : "speaker.slash")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.primaryTextColor)
                        .frame(width: 40, height: 40)
                        .background(theme.hairlineColor, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.isSpeakerOn ? "Mute replies" : "Read replies aloud")
                PrimaryCircleButton(systemImage: "xmark", size: 40, accessibilityLabel: "End voice mode", action: onEnd)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .animation(.snappy, value: controller.phase)
    }

    @ViewBuilder
    private var micContent: some View {
        switch controller.phase {
        case .muted:
            Image(systemName: "mic.slash")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(theme.destructiveColor)
        case .transcribing, .waitingForReply, .starting:
            ProgressView()
        case .speaking:
            Image(systemName: "waveform")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(theme.primaryTextColor)
                .symbolEffect(.variableColor.iterative, isActive: true)
        case .listening:
            VoiceLevelBars(level: { controller.inputLevel })
                .foregroundStyle(theme.primaryTextColor)
                .scaleEffect(1.3)
        }
    }
}

/// "Voice chat ended 31s" with thumbs for the last reply, shown above the composer after voice mode.
struct VoiceChatEndedPill: View {
    let duration: TimeInterval
    let feedback: MessageFeedback?
    let onFeedback: (MessageFeedback?) -> Void

    @Environment(\.chatTheme) private var theme

    static func durationText(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration.rounded()))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .semibold))
                Text("Voice chat ended")
                    .font(theme.captionFont.weight(.semibold))
                Text(Self.durationText(duration))
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .monospacedDigit()
            }
            .foregroundStyle(theme.primaryTextColor)
            Button {
                onFeedback(feedback == .positive ? nil : .positive)
            } label: {
                Image(systemName: feedback == .positive ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .accessibilityLabel("Good voice chat")
            Button {
                onFeedback(feedback == .negative ? nil : .negative)
            } label: {
                Image(systemName: feedback == .negative ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            .accessibilityLabel("Bad voice chat")
        }
        .buttonStyle(.plain)
        .font(.system(size: 14))
        .foregroundStyle(theme.secondaryTextColor)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }
}
