import Foundation

/// An sRGB color token stored as components so it can live below the UI layer.
public struct RGBAColor: Sendable, Hashable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA`, with or without the leading `#`.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.allSatisfy(\.isHexDigit) else { return nil }
        if text.count == 3 {
            text = text.map { "\($0)\($0)" }.joined()
        }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
        if text.count == 6 {
            self.init(
                red: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255
            )
        } else {
            self.init(
                red: Double((value >> 24) & 0xFF) / 255,
                green: Double((value >> 16) & 0xFF) / 255,
                blue: Double((value >> 8) & 0xFF) / 255,
                alpha: Double(value & 0xFF) / 255
            )
        }
    }

    /// Non-failable initializer for compile-time constants. Invalid input yields magenta so mistakes are visible.
    public static func hex(_ hex: String) -> RGBAColor {
        RGBAColor(hex: hex) ?? RGBAColor(red: 1, green: 0, blue: 1)
    }

    public var hexString: String {
        let components = [red, green, blue].map { Int(($0 * 255).rounded()) }
        var text = "#" + components.map { String(format: "%02X", $0) }.joined()
        if alpha < 1 {
            text += String(format: "%02X", Int((alpha * 255).rounded()))
        }
        return text
    }

    public func withAlpha(_ alpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

public struct ChatColorTokens: Sendable, Hashable, Codable {
    public var canvas: RGBAColor
    public var surface: RGBAColor
    public var elevatedSurface: RGBAColor
    public var userBubble: RGBAColor
    public var primaryText: RGBAColor
    public var secondaryText: RGBAColor
    public var mutedText: RGBAColor
    public var accent: RGBAColor
    public var onAccent: RGBAColor
    public var separator: RGBAColor
    public var codeBackground: RGBAColor
    public var destructive: RGBAColor
    public var success: RGBAColor
    /// Cautions, such as a usage warning beside an effort level. `nil` uses `defaultWarning`.
    public var warning: RGBAColor?

    public static let defaultWarning = RGBAColor.hex("#E0A040")

    public init(
        canvas: RGBAColor,
        surface: RGBAColor,
        elevatedSurface: RGBAColor,
        userBubble: RGBAColor,
        primaryText: RGBAColor,
        secondaryText: RGBAColor,
        mutedText: RGBAColor,
        accent: RGBAColor,
        onAccent: RGBAColor,
        separator: RGBAColor,
        codeBackground: RGBAColor,
        destructive: RGBAColor,
        success: RGBAColor,
        warning: RGBAColor? = nil
    ) {
        self.canvas = canvas
        self.surface = surface
        self.elevatedSurface = elevatedSurface
        self.userBubble = userBubble
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.mutedText = mutedText
        self.accent = accent
        self.onAccent = onAccent
        self.separator = separator
        self.codeBackground = codeBackground
        self.destructive = destructive
        self.success = success
        self.warning = warning
    }
}

public struct ChatTypographyTokens: Sendable, Hashable, Codable {
    public enum Design: String, Sendable, Hashable, Codable {
        case `default`
        case serif
        case rounded
        case monospaced
    }

    public var bodySize: Double
    public var bodyLineSpacing: Double
    public var captionSize: Double
    public var headlineSize: Double
    public var greetingSize: Double
    public var greetingDesign: Design
    public var codeSize: Double

    public init(bodySize: Double = 17, bodyLineSpacing: Double = 4, captionSize: Double = 13, headlineSize: Double = 20, greetingSize: Double = 32, greetingDesign: Design = .serif, codeSize: Double = 14) {
        self.bodySize = bodySize
        self.bodyLineSpacing = bodyLineSpacing
        self.captionSize = captionSize
        self.headlineSize = headlineSize
        self.greetingSize = greetingSize
        self.greetingDesign = greetingDesign
        self.codeSize = codeSize
    }
}

public struct ChatRadiusTokens: Sendable, Hashable, Codable {
    public var bubble: Double
    public var card: Double
    public var composer: Double
    public var chip: Double
    public var codeBlock: Double

    public init(bubble: Double = 22, card: Double = 16, composer: Double = 28, chip: Double = 12, codeBlock: Double = 12) {
        self.bubble = bubble
        self.card = card
        self.composer = composer
        self.chip = chip
        self.codeBlock = codeBlock
    }
}

/// Every color, font size, and radius used by the UI layer comes from here.
public struct ChatTheme: Sendable, Hashable, Codable {
    public var colors: ChatColorTokens
    public var typography: ChatTypographyTokens
    public var radii: ChatRadiusTokens

    public init(colors: ChatColorTokens, typography: ChatTypographyTokens = ChatTypographyTokens(), radii: ChatRadiusTokens = ChatRadiusTokens()) {
        self.colors = colors
        self.typography = typography
        self.radii = radii
    }

    public static let defaultDark = ChatTheme(
        colors: ChatColorTokens(
            canvas: .hex("#1A1918"),
            surface: .hex("#242321"),
            elevatedSurface: .hex("#2E2D2A"),
            userBubble: .hex("#212936"),
            primaryText: .hex("#F3F2EE"),
            secondaryText: .hex("#9E9C96"),
            mutedText: .hex("#787671"),
            accent: .hex("#D97757"),
            onAccent: .hex("#FFFFFF"),
            separator: .hex("#F3F2EE").withAlpha(0.1),
            codeBackground: .hex("#161514"),
            destructive: .hex("#E5534B"),
            success: .hex("#57A773"),
            warning: .hex("#E8A33D")
        )
    )

    public static let defaultLight = ChatTheme(
        colors: ChatColorTokens(
            canvas: .hex("#FAF9F5"),
            surface: .hex("#FFFFFF"),
            elevatedSurface: .hex("#F0EEE6"),
            userBubble: .hex("#E8EDF5"),
            primaryText: .hex("#1A1918"),
            secondaryText: .hex("#5E5D59"),
            mutedText: .hex("#87867F"),
            accent: .hex("#C6613F"),
            onAccent: .hex("#FFFFFF"),
            separator: .hex("#1A1918").withAlpha(0.1),
            codeBackground: .hex("#F3F1EA"),
            destructive: .hex("#C9372C"),
            success: .hex("#2F7D4F"),
            warning: .hex("#A8640A")
        )
    )
}

/// Host-app branding. Copy here is shown verbatim, so keep it plain and literal.
public struct OpenChatBrandConfig: Sendable, Hashable, Codable {
    public var appName: String
    public var assistantName: String
    /// SF Symbol or asset name for the brand mark on the empty state. Empty means greeting only.
    public var brandMarkImageName: String
    public var greeting: String
    public var composerPlaceholder: String
    public var incognitoNotice: String
    /// Shown under the latest finished reply. `nil` hides it.
    public var disclaimer: String?
    public var darkTheme: ChatTheme
    public var lightTheme: ChatTheme

    public init(
        appName: String = "Open Chat",
        assistantName: String = "Assistant",
        brandMarkImageName: String = "leaf",
        greeting: String = "How can I help you today?",
        composerPlaceholder: String = "Ask anything",
        incognitoNotice: String = "Incognito chats aren't saved to your history.",
        disclaimer: String? = OpenChatBrandConfig.defaultDisclaimer,
        darkTheme: ChatTheme = .defaultDark,
        lightTheme: ChatTheme = .defaultLight
    ) {
        self.appName = appName
        self.assistantName = assistantName
        self.brandMarkImageName = brandMarkImageName
        self.greeting = greeting
        self.composerPlaceholder = composerPlaceholder
        self.incognitoNotice = incognitoNotice
        self.disclaimer = disclaimer
        self.darkTheme = darkTheme
        self.lightTheme = lightTheme
    }

    public static let defaultDisclaimer = "AI can make mistakes. Please check its work."

    public static let `default` = OpenChatBrandConfig()
}
