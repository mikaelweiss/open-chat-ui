import Foundation
import SwiftUI
import OpenChatUI

/// Original and translated text with Copy and Read Aloud.
public struct TranslationCardView: View {
    public let payload: TranslationPayload
    public let artifactID: String
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme
    @Environment(\.capabilityViewRegistry) private var registry

    public init(payload: TranslationPayload, artifactID: String, context: any CapabilityViewContext) {
        self.payload = payload
        self.artifactID = artifactID
        self.context = context
    }

    private var speechID: String { "translation-\(artifactID)" }

    public var body: some View {
        CapabilityCard {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    CardFieldLabel(text: payload.sourceLanguage)
                    Text(payload.sourceText)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                CardHairline()
                VStack(alignment: .leading, spacing: 6) {
                    CardFieldLabel(text: payload.targetLanguage)
                    Text(payload.translatedText)
                        .font(theme.bodyFont(size: theme.typography.headlineSize, weight: .semibold))
                        .foregroundStyle(theme.primaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if let pronunciation = payload.pronunciation, !pronunciation.isEmpty {
                        Text(pronunciation)
                            .font(theme.bodyFont(size: 15, italic: true))
                            .foregroundStyle(theme.mutedTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 10) {
                    CapabilityPillButton("Copy", systemImage: "doc.on.doc", style: .outline) {
                        context.copyToClipboard(payload.translatedText)
                    }
                    readAloudButton
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder private var readAloudButton: some View {
        if let voice = registry?.voice {
            let isSpeaking = voice.isSpeaking && voice.speakingMessageID == speechID
            CapabilityPillButton(isSpeaking ? "Stop" : "Read Aloud", systemImage: isSpeaking ? "stop.fill" : "speaker.wave.2", style: .subtle) {
                if isSpeaking {
                    voice.stopSpeaking()
                } else {
                    let text = payload.translatedText
                    let id = speechID
                    Task { await voice.readAloud(text, messageID: id) }
                }
            }
        } else {
            CapabilityPillButton("Read Aloud", systemImage: "speaker.wave.2", style: .subtle, isEnabled: false) {}
                .accessibilityHint("Read Aloud isn't set up in this app.")
        }
    }
}
