import Foundation
import SwiftUI

// MARK: - Colors

extension Color {
    /// Bridges a layer-neutral color token into SwiftUI.
    public init(chatColor: RGBAColor) {
        self.init(.sRGB, red: chatColor.red, green: chatColor.green, blue: chatColor.blue, opacity: chatColor.alpha)
    }
}

extension RGBAColor {
    /// Linear blend toward `other`. `amount` 0 keeps `self`, 1 returns `other`.
    public func mixed(with other: RGBAColor, amount: Double) -> RGBAColor {
        let t = min(max(amount, 0), 1)
        return RGBAColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }

    /// Relative luminance per WCAG, used to pick a light or dark system appearance.
    public var relativeLuminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }
}

extension ChatTheme {
    public var canvasColor: Color { Color(chatColor: colors.canvas) }
    public var surfaceColor: Color { Color(chatColor: colors.surface) }
    public var elevatedSurfaceColor: Color { Color(chatColor: colors.elevatedSurface) }
    public var userBubbleColor: Color { Color(chatColor: colors.userBubble) }
    public var primaryTextColor: Color { Color(chatColor: colors.primaryText) }
    public var secondaryTextColor: Color { Color(chatColor: colors.secondaryText) }
    public var mutedTextColor: Color { Color(chatColor: colors.mutedText) }
    public var accentColor: Color { Color(chatColor: colors.accent) }
    public var onAccentColor: Color { Color(chatColor: colors.onAccent) }
    public var separatorColor: Color { Color(chatColor: colors.separator) }
    public var codeBackgroundColor: Color { Color(chatColor: colors.codeBackground) }
    public var destructiveColor: Color { Color(chatColor: colors.destructive) }
    public var successColor: Color { Color(chatColor: colors.success) }
    public var warningColor: Color { Color(chatColor: colors.warning ?? ChatColorTokens.defaultWarning) }

    /// 1pt card border: primary text at 8% opacity (white on the dark theme).
    public var hairlineColor: Color { Color(chatColor: colors.primaryText.withAlpha(0.08)) }
    /// Solid fill for the primary action in a group (Send, Allow once, New chat).
    public var primaryActionFill: Color { primaryTextColor }
    /// Foreground on `primaryActionFill`.
    public var primaryActionForeground: Color { canvasColor }
    /// Find-in-session match highlight.
    public var highlightColor: Color { Color(chatColor: colors.accent.withAlpha(0.35)) }
    /// Recording indicator on the mic button.
    public var recordingColor: Color { destructiveColor }
    /// Numbered selection badges in the photo grid.
    public var selectionBadgeColor: Color {
        Color(chatColor: colors.userBubble.mixed(with: RGBAColor(red: 0.2, green: 0.5, blue: 1), amount: 0.85))
    }

    /// Whether the canvas is dark enough that system chrome should use the dark appearance.
    public var prefersDarkAppearance: Bool {
        colors.canvas.relativeLuminance < 0.4
    }

    public var colorScheme: ColorScheme {
        prefersDarkAppearance ? .dark : .light
    }

    // MARK: Typography

    public var bodyFont: Font { .system(size: typography.bodySize) }
    public var captionFont: Font { .system(size: typography.captionSize) }
    public var headlineFont: Font { .system(size: typography.headlineSize, weight: .semibold) }
    public var greetingFont: Font { .system(.title2, design: typography.greetingDesign.fontDesign) }
    public var codeFont: Font { .system(size: typography.codeSize, design: .monospaced) }
    /// Serif brand title in the sidebar header.
    public var brandTitleFont: Font { .system(.title3, design: typography.greetingDesign.fontDesign).weight(.semibold) }

    public func bodyFont(size: Double? = nil, weight: Font.Weight = .regular, italic: Bool = false, monospaced: Bool = false) -> Font {
        var font = Font.system(size: size ?? typography.bodySize, weight: weight, design: monospaced ? .monospaced : .default)
        if italic { font = font.italic() }
        return font
    }

    // MARK: Syntax colors

    /// Code colors derived from the theme tokens so host themes stay consistent.
    public var syntaxPalette: SyntaxPalette {
        SyntaxPalette(
            plain: primaryTextColor,
            keyword: accentColor,
            string: successColor,
            comment: mutedTextColor,
            type: Color(chatColor: colors.userBubble.mixed(with: colors.primaryText, amount: 0.62)),
            number: Color(chatColor: colors.accent.mixed(with: colors.primaryText, amount: 0.45))
        )
    }
}

public struct SyntaxPalette: Sendable {
    public var plain: Color
    public var keyword: Color
    public var string: Color
    public var comment: Color
    public var type: Color
    public var number: Color

    public init(plain: Color, keyword: Color, string: Color, comment: Color, type: Color, number: Color) {
        self.plain = plain
        self.keyword = keyword
        self.string = string
        self.comment = comment
        self.type = type
        self.number = number
    }

    public func color(for kind: SyntaxTokenKind) -> Color {
        switch kind {
        case .plain: return plain
        case .keyword: return keyword
        case .string: return string
        case .comment: return comment
        case .type: return type
        case .number: return number
        }
    }
}

extension ChatTypographyTokens.Design {
    public var fontDesign: Font.Design {
        switch self {
        case .default: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        }
    }
}

// MARK: - Brand mark

/// What the optional brand mark shows. Stored in `OpenChatBrandConfig.brandMarkImageName` so the config stays `Codable`.
public enum OpenChatBrandMarkSource: Sendable, Hashable {
    /// No brand mark; the empty state shows only the greeting.
    case none
    /// An SF Symbol, tinted with the theme accent color.
    case symbol(String)
    /// An image asset from the host app's bundle, drawn as is.
    case asset(String)

    private static let symbolPrefix = "symbol:"
    private static let assetPrefix = "asset:"

    public init(storedName: String) {
        let name = storedName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "none" {
            self = .none
        } else if name.hasPrefix(Self.assetPrefix) {
            self = .asset(String(name.dropFirst(Self.assetPrefix.count)))
        } else if name.hasPrefix(Self.symbolPrefix) {
            self = .symbol(String(name.dropFirst(Self.symbolPrefix.count)))
        } else {
            self = .symbol(name)
        }
    }

    public var storedName: String {
        switch self {
        case .none: return ""
        case .symbol(let name): return Self.symbolPrefix + name
        case .asset(let name): return Self.assetPrefix + name
        }
    }
}

extension OpenChatBrandConfig {
    /// Selects `lightTheme` or `darkTheme` to match the system color scheme.
    public func theme(for colorScheme: ColorScheme) -> ChatTheme {
        colorScheme == .light ? lightTheme : darkTheme
    }

    /// Optional brand mark shown on the empty state when configured by the host app. Defaults to `.none`.
    public var mark: OpenChatBrandMarkSource {
        get { OpenChatBrandMarkSource(storedName: brandMarkImageName) }
        set { brandMarkImageName = newValue.storedName }
    }

    /// The configured greeting, or a time-of-day greeting when the host kept the default.
    public func resolvedGreeting(at date: Date = Date(), calendar: Calendar = .current) -> String {
        guard greeting == OpenChatBrandConfig.default.greeting else { return greeting }
        return OpenChatGreeting.timeOfDay(hour: calendar.component(.hour, from: date))
    }

    /// `Ask <Assistant>` unless the host set its own placeholder.
    public var resolvedComposerPlaceholder: String {
        guard composerPlaceholder == OpenChatBrandConfig.default.composerPlaceholder else { return composerPlaceholder }
        return "Ask \(assistantName)"
    }

    public var resolvedIncognitoNotice: String {
        guard incognitoNotice == OpenChatBrandConfig.default.incognitoNotice else { return incognitoNotice }
        return "Incognito sessions stay out of your history, memory, and search."
    }
}

public enum OpenChatGreeting {
    public static func timeOfDay(hour: Int) -> String {
        switch hour {
        case 5..<12: return "Good morning."
        case 12..<17: return "Good afternoon."
        default: return "Good evening."
        }
    }
}

/// Optional brand mark: an SF Symbol or host image asset when `OpenChatBrandConfig.mark` is set.
public struct OpenChatBrandMark: View {
    public var size: CGFloat
    /// Gently pulses the mark when used as a streaming indicator.
    public var isAnimating: Bool

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    public init(size: CGFloat = 44, isAnimating: Bool = false) {
        self.size = size
        self.isAnimating = isAnimating
    }

    public var body: some View {
        if brand.mark != .none {
            Group {
                if isAnimating {
                    TimelineView(.animation) { context in
                        let phase = (sin(context.date.timeIntervalSinceReferenceDate * 3) + 1) / 2
                        mark.opacity(0.45 + 0.55 * phase)
                    }
                } else {
                    mark
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var mark: some View {
        switch brand.mark {
        case .none:
            EmptyView()
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.82, weight: .regular))
                .foregroundStyle(theme.accentColor)
        case .asset(let name):
            Image(name)
                .resizable()
                .scaledToFit()
        }
    }
}
