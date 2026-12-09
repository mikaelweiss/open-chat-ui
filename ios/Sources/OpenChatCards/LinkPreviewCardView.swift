import Foundation
import SwiftUI
import OpenChatUI

/// A web source: optional image, site badge, title, and snippet. Opens in Safari inside the app on iOS.
public struct LinkPreviewCardView: View {
    public let payload: LinkPreviewPayload
    public let context: any CapabilityViewContext

    @State private var openLink: IdentifiedURL?

    @Environment(\.chatTheme) private var theme

    public init(payload: LinkPreviewPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    public var body: some View {
        Button {
            openLink = IdentifiedURL(url: payload.url)
        } label: {
            CapabilityCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if payload.imageURL != nil {
                        CapabilityRemoteImage(url: payload.imageURL)
                            .frame(maxWidth: .infinity)
                            .frame(height: 140)
                            .clipped()
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            FaviconBadge(url: payload.url)
                            Text(payload.siteName ?? CardText.domain(of: payload.url))
                                .font(theme.captionFont.weight(.semibold))
                                .foregroundStyle(theme.secondaryTextColor)
                                .lineLimit(1)
                        }
                        Text(payload.title)
                            .font(theme.bodyFont.weight(.semibold))
                            .foregroundStyle(theme.primaryTextColor)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        if let snippet = payload.snippet, !snippet.isEmpty {
                            Text(snippet)
                                .font(theme.bodyFont(size: 15))
                                .foregroundStyle(theme.secondaryTextColor)
                                .multilineTextAlignment(.leading)
                                .lineLimit(3)
                        }
                        Text(CardText.domain(of: payload.url))
                            .font(theme.captionFont)
                            .foregroundStyle(theme.mutedTextColor)
                            .lineLimit(1)
                    }
                    .padding(14)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the page.")
        .contextMenu {
            Button {
                context.copyToClipboard(payload.url.absoluteString)
            } label: {
                Label("Copy link", systemImage: "link")
            }
            Button {
                context.share(.url(payload.url))
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        .cardOpensWebLinks($openLink)
    }
}
