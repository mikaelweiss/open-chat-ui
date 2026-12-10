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

/// A short transient message: a small centered glass capsule above the composer. Tap to dismiss.
struct NoticeBanner: View {
    let message: String
    var onDismiss: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Button(action: onDismiss) {
            Text(message)
                .font(theme.bodyFont(size: 15))
                .foregroundStyle(theme.primaryTextColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassEffect(.regular, in: .capsule)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityHint("Dismisses this message")
    }
}

/// "Rename" popover: a name field with Cancel and Save, anchored to what's being renamed.
struct RenamePopover: View {
    @Binding var text: String
    let onCancel: () -> Void
    let onSave: (String) -> Void

    @Environment(\.chatTheme) private var theme
    @FocusState private var isFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Rename")
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
                Text("Enter a new name")
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
            }
            TextField("Name", text: $text, prompt: Text("Name"))
                .labelsHidden()
                .font(theme.bodyFont)
                .foregroundStyle(theme.primaryTextColor)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { if !trimmed.isEmpty { onSave(trimmed) } }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(theme.elevatedSurfaceColor, in: Capsule())
            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(theme.bodyFont.weight(.medium))
                        .foregroundStyle(theme.primaryTextColor)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(theme.elevatedSurfaceColor, in: Capsule())
                }
                Button {
                    onSave(trimmed)
                } label: {
                    Text("Save")
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(theme.primaryActionForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(theme.primaryActionFill.opacity(trimmed.isEmpty ? 0.4 : 1), in: Capsule())
                }
                .disabled(trimmed.isEmpty)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(width: 300)
        .presentationCompactAdaptation(.popover)
        .onAppear { isFocused = true }
    }
}
