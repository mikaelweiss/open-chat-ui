import SwiftUI

/// A circular Liquid Glass icon button for floating chrome. Never use inside message cells.
public struct GlassCircleButton<Label: View>: View {
    public var size: CGFloat
    public var accessibilityLabel: String
    public var action: () -> Void
    @ViewBuilder public var label: () -> Label

    @Environment(\.chatTheme) private var theme

    public init(size: CGFloat = 44, accessibilityLabel: String, action: @escaping () -> Void, @ViewBuilder label: @escaping () -> Label) {
        self.size = size
        self.accessibilityLabel = accessibilityLabel
        self.action = action
        self.label = label
    }

    public var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(theme.primaryTextColor)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(accessibilityLabel)
    }
}

extension GlassCircleButton where Label == Image {
    public init(systemImage: String, size: CGFloat = 44, accessibilityLabel: String, action: @escaping () -> Void) {
        self.init(size: size, accessibilityLabel: accessibilityLabel, action: action) {
            Image(systemName: systemImage)
        }
    }
}

/// The solid off-white circle used for Send, Stop, voice mode, and New chat.
struct PrimaryCircleButton: View {
    var systemImage: String
    var size: CGFloat = 36
    /// Nudges glyphs whose drawing sits off-center in their box, such as `square.and.pencil`.
    var glyphOffset: CGSize = .zero
    var accessibilityLabel: String
    var action: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(theme.primaryActionForeground)
                .offset(glyphOffset)
                .frame(width: size, height: size)
                .background(theme.primaryActionFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// `square.and.pencil` draws its pencil past the square's top-right corner, so a box-centered glyph
/// looks low. This offset centers it by eye.
let newChatGlyphOffset = CGSize(width: -0.5, height: -1.5)

/// Two uneven horizontal bars: the sidebar menu glyph.
public struct MenuBarsGlyph: View {
    @Environment(\.chatTheme) private var theme

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().frame(width: 18, height: 2.2)
            Capsule().frame(width: 11, height: 2.2)
        }
        .foregroundStyle(theme.primaryTextColor)
        .frame(width: 20, height: 14, alignment: .leading)
    }
}

/// An original ghost outline for the Incognito button: a domed body with a scalloped hem and two eyes.
public struct GhostShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        let radius = width / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        let scallops = 3
        let step = width / CGFloat(scallops)
        for index in 0..<scallops {
            let endX = rect.maxX - step * CGFloat(index + 1)
            let controlX = endX + step / 2
            path.addQuadCurve(to: CGPoint(x: endX, y: rect.maxY), control: CGPoint(x: controlX, y: rect.maxY - height * 0.2))
        }
        path.closeSubpath()
        return path
    }
}

public struct GhostGlyph: View {
    @Environment(\.chatTheme) private var theme

    public init() {}

    public var body: some View {
        ZStack {
            GhostShape()
                .stroke(theme.primaryTextColor, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
            HStack(spacing: 4) {
                Capsule().frame(width: 2.4, height: 3.6)
                Capsule().frame(width: 2.4, height: 3.6)
            }
            .foregroundStyle(theme.primaryTextColor)
            .offset(y: -2)
        }
        .frame(width: 16, height: 18)
    }
}

/// A rounded card with the theme surface and a 1pt hairline border. Safe inside scrolling cells.
struct ChatCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    @Environment(\.chatTheme) private var theme

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
                    .strokeBorder(theme.hairlineColor, lineWidth: 1)
            )
    }
}

/// A short transient message shown above the composer.
struct NoticeBanner: View {
    let message: String
    var onDismiss: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(theme.secondaryTextColor)
            Text(message)
                .font(theme.captionFont)
                .foregroundStyle(theme.primaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.secondaryTextColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: theme.radii.chip))
    }
}
