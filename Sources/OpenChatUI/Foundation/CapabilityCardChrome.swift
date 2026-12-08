import Foundation
import SwiftUI

// Shared building blocks for opt-in capability cards. L4 modules can't depend on each other,
// so the card surface, pills, and payload-decoding registration live here.

extension ChatTheme {
    /// Card fill: the surface token nudged toward the canvas (`#222120` on the default dark theme).
    public var cardFillColor: Color { Color(chatColor: colors.surface.mixed(with: colors.canvas, amount: 0.25)) }
    /// Inner rows and chips inside a card.
    public var cardInsetColor: Color { Color(chatColor: colors.surface.mixed(with: colors.elevatedSurface, amount: 0.6)) }
    /// Capability cards sit slightly rounder than generic cards (20pt with the default tokens).
    public var capabilityCardRadius: CGFloat { CGFloat(radii.card + 4) }
}

/// A dark elevated card with a 1pt hairline border. Safe inside scrolling message cells (no glass).
public struct CapabilityCard<Content: View>: View {
    public var padding: CGFloat
    @ViewBuilder public var content: () -> Content

    @Environment(\.chatTheme) private var theme

    public init(padding: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    public var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.cardFillColor, in: RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous)
                    .strokeBorder(theme.hairlineColor, lineWidth: 1)
            )
    }
}

/// Icon, title, and optional subtitle at the top of a card.
public struct CapabilityCardHeader<Trailing: View>: View {
    public var systemImage: String?
    public var title: String
    public var subtitle: String?
    @ViewBuilder public var trailing: () -> Trailing

    @Environment(\.chatTheme) private var theme

    public init(systemImage: String? = nil, title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 28, height: 28)
                    .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension CapabilityCardHeader where Trailing == EmptyView {
    public init(systemImage: String? = nil, title: String, subtitle: String? = nil) {
        self.init(systemImage: systemImage, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Capsule action button used on cards: a solid primary pill, an outline pill, or a quiet tinted pill.
public struct CapabilityPillButton: View {
    public enum Style: Sendable, Hashable {
        case primary
        case outline
        case subtle
    }

    public var title: String
    public var systemImage: String?
    public var style: Style
    public var isEnabled: Bool
    public var fillsWidth: Bool
    public var action: @MainActor () -> Void

    @Environment(\.chatTheme) private var theme

    public init(_ title: String, systemImage: String? = nil, style: Style = .primary, isEnabled: Bool = true, fillsWidth: Bool = false, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.style = style
        self.isEnabled = isEnabled
        self.fillsWidth = fillsWidth
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(theme.bodyFont(size: 15, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(background)
            .overlay {
                if style == .outline {
                    Capsule().strokeBorder(theme.primaryTextColor.opacity(0.25), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private var foreground: Color {
        style == .primary ? theme.primaryActionForeground : theme.primaryTextColor
    }

    @ViewBuilder private var background: some View {
        switch style {
        case .primary: Capsule().fill(theme.primaryActionFill)
        case .outline: Capsule().fill(Color.clear)
        case .subtle: Capsule().fill(theme.cardInsetColor)
        }
    }
}

/// A remote image with a neutral placeholder while loading or when the image can't be loaded.
public struct CapabilityRemoteImage: View {
    public var url: URL?
    public var contentMode: ContentMode
    public var placeholderSymbol: String

    @Environment(\.chatTheme) private var theme

    public init(url: URL?, contentMode: ContentMode = .fill, placeholderSymbol: String = "photo") {
        self.url = url
        self.contentMode = contentMode
        self.placeholderSymbol = placeholderSymbol
    }

    public var body: some View {
        if let url {
            AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: contentMode)
                case .empty:
                    placeholder(showsProgress: true)
                default:
                    placeholder(showsProgress: false)
                }
            }
        } else {
            placeholder(showsProgress: false)
        }
    }

    private func placeholder(showsProgress: Bool) -> some View {
        ZStack {
            theme.cardInsetColor
            if showsProgress {
                ProgressView().tint(theme.mutedTextColor)
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: 20))
                    .foregroundStyle(theme.mutedTextColor)
            }
        }
    }
}

/// Plain-language card for content that can't be shown, for example a payload that failed to decode.
public struct CapabilityUnavailableCard: View {
    public var title: String
    public var message: String
    public var systemImage: String

    @Environment(\.chatTheme) private var theme

    public init(title: String, message: String = "This card can't be shown.", systemImage: String = "exclamationmark.triangle") {
        self.title = title
        self.message = message
        self.systemImage = systemImage
    }

    public var body: some View {
        CapabilityCard {
            CapabilityCardHeader(systemImage: systemImage, title: title, subtitle: message)
        }
        .accessibilityElement(children: .combine)
    }
}

extension CapabilityViewRegistry {
    /// Registers a card renderer that decodes the artifact's payload as `Payload`.
    ///
    /// Payloads that fail to decode show a plain "can't be shown" card and log the details.
    public func registerCard<Payload: Decodable, Content: View>(
        capabilityID: String,
        payload: Payload.Type,
        @ViewBuilder view: @escaping @MainActor (Payload, ArtifactItem, any CapabilityViewContext) -> Content
    ) {
        registerArtifactView(capabilityID: capabilityID) { artifact, context in
            do {
                let decoded = try artifact.decodePayload(Payload.self)
                return AnyView(view(decoded, artifact, context))
            } catch {
                OpenChatLog(category: "UI.Cards").error("Card payload for \(capabilityID) failed to decode: \(error)")
                return AnyView(CapabilityUnavailableCard(title: artifact.title))
            }
        }
    }
}
