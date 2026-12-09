import Foundation
import SwiftUI
import OpenChatUI

/// An interactive mini-app rendered inline in a sandboxed web view that sizes itself to its content.
public struct InlineWidgetCardView: View {
    public let artifact: ArtifactItem
    public let context: any CapabilityViewContext

    private let payload: InteractiveWidgetPayload?

    @State private var height: CGFloat

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(artifact: ArtifactItem, context: any CapabilityViewContext) {
        self.artifact = artifact
        self.context = context
        let resolved: InteractiveWidgetPayload?
        if let decoded = try? artifact.decodePayload(InteractiveWidgetPayload.self) {
            resolved = decoded
        } else if case .inline(let html) = artifact.storage, artifact.mimeType.lowercased().hasPrefix("text/html") {
            resolved = InteractiveWidgetPayload(title: artifact.title, html: html)
        } else {
            resolved = nil
        }
        payload = resolved
        let initial = resolved?.initialHeight ?? 320
        let range = WidgetBridgeMessage.heightRange
        _height = State(initialValue: CGFloat(min(max(initial, range.lowerBound), range.upperBound)))
    }

    public var body: some View {
        if let payload {
            CapabilityCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    CapabilityCardHeader(systemImage: "square.grid.2x2", title: payload.title)
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    webContent(payload)
                }
            }
        } else {
            CapabilityUnavailableCard(title: artifact.title)
        }
    }

    @ViewBuilder
    private func webContent(_ payload: InteractiveWidgetPayload) -> some View {
        #if os(iOS) || os(macOS)
        SandboxedWebView(
            html: payload.html,
            isScrollEnabled: false,
            onMessage: { message in handle(message, allowsFollowUp: payload.allowsFollowUp) },
            onOpenExternalURL: { url in openURL(url) }
        )
        .frame(height: height)
        .accessibilityLabel(payload.title)
        #else
        Text("Previews aren't available on this platform.")
            .font(theme.captionFont)
            .foregroundStyle(theme.mutedTextColor)
            .padding(16)
        #endif
    }

    private func handle(_ message: WidgetBridgeMessage, allowsFollowUp: Bool) {
        switch message {
        case .resize(let newHeight):
            let target = CGFloat(newHeight)
            guard abs(target - height) > 1 else { return }
            withAnimation(.snappy(duration: 0.2)) { height = target }
        case .sendFollowUp(let text):
            guard allowsFollowUp else { return }
            context.sendFollowUp(text)
        case .copy(let text):
            context.copyToClipboard(text)
        }
    }
}
