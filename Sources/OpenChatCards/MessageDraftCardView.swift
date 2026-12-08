import Foundation
import SwiftUI
import OpenChatUI
#if os(iOS) && canImport(MessageUI)
import MessageUI
#endif

/// An email or text message draft with Copy and Send. Nothing is sent until the person sends it themselves.
public struct MessageDraftCardView: View {
    public let payload: MessageDraftPayload
    public let context: any CapabilityViewContext

    @State private var composer: ComposerKind?
    @State private var isExpanded = false

    @Environment(\.chatTheme) private var theme

    public init(payload: MessageDraftPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    enum ComposerKind: String, Identifiable {
        case mail
        case text
        var id: String { rawValue }
    }

    private var isEmail: Bool { payload.channel == .email }

    public var body: some View {
        CapabilityCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: isEmail ? "envelope" : "message")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.secondaryTextColor)
                        .accessibilityHidden(true)
                    Text(MessageDraftText.channelTitle(payload.channel))
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(theme.primaryTextColor)
                    Spacer()
                }
                if !payload.recipients.isEmpty {
                    field("To", payload.recipients.joined(separator: ", "))
                }
                if let approach = payload.approach, !approach.isEmpty {
                    field("Approach", approach)
                }
                if isEmail, let subject = payload.subject, !subject.isEmpty {
                    field("Subject", subject)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(payload.body)
                        .font(theme.bodyFont(size: 15))
                        .foregroundStyle(theme.primaryTextColor)
                        .lineLimit(isExpanded ? nil : 6)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if payload.body.count > 280 {
                        Button {
                            withAnimation(.snappy) { isExpanded.toggle() }
                        } label: {
                            Text(isExpanded ? "Show less" : "Show more")
                                .font(theme.captionFont.weight(.semibold))
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack(spacing: 10) {
                    Spacer()
                    CapabilityPillButton("Copy", systemImage: "doc.on.doc", style: .outline) {
                        context.copyToClipboard(MessageDraftText.shareText(payload))
                    }
                    CapabilityPillButton(MessageDraftText.sendTitle(payload.channel), systemImage: "paperplane") {
                        send()
                    }
                }
            }
        }
        .modifier(ComposerPresenter(composer: $composer, payload: payload))
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            CardFieldLabel(text: label)
            Text(value)
                .font(theme.bodyFont(size: 15))
                .foregroundStyle(theme.primaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func send() {
        #if os(iOS) && canImport(MessageUI)
        if isEmail, MFMailComposeViewController.canSendMail() {
            composer = .mail
            return
        }
        if !isEmail, MFMessageComposeViewController.canSendText() {
            composer = .text
            return
        }
        #endif
        // No Mail account or Messages on this device: hand the text to the share sheet instead.
        context.share(.text(MessageDraftText.shareText(payload)))
    }
}

private struct ComposerPresenter: ViewModifier {
    @Binding var composer: MessageDraftCardView.ComposerKind?
    let payload: MessageDraftPayload

    func body(content: Content) -> some View {
        #if os(iOS) && canImport(MessageUI)
        content.sheet(item: $composer) { kind in
            switch kind {
            case .mail:
                MailComposeView(payload: payload) { composer = nil }
                    .ignoresSafeArea()
            case .text:
                MessageComposeView(payload: payload) { composer = nil }
                    .ignoresSafeArea()
            }
        }
        #else
        content
        #endif
    }
}

#if os(iOS) && canImport(MessageUI)
/// System Mail compose sheet prefilled from the draft.
struct MailComposeView: UIViewControllerRepresentable {
    let payload: MessageDraftPayload
    let onFinish: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients(payload.recipients)
        if let subject = payload.subject {
            controller.setSubject(subject)
        }
        controller.setMessageBody(payload.body, isHTML: false)
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: @MainActor () -> Void

        init(onFinish: @escaping @MainActor () -> Void) {
            self.onFinish = onFinish
        }

        nonisolated func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?) {
            Task { @MainActor in
                self.onFinish()
            }
        }
    }
}

/// System Messages compose sheet prefilled from the draft.
struct MessageComposeView: UIViewControllerRepresentable {
    let payload: MessageDraftPayload
    let onFinish: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.messageComposeDelegate = context.coordinator
        controller.recipients = payload.recipients
        controller.body = payload.body
        return controller
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onFinish: @MainActor () -> Void

        init(onFinish: @escaping @MainActor () -> Void) {
            self.onFinish = onFinish
        }

        nonisolated func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            Task { @MainActor in
                self.onFinish()
            }
        }
    }
}
#endif
