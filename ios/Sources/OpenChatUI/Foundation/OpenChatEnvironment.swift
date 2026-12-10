import SwiftUI

private struct ChatThemeKey: EnvironmentKey {
    static let defaultValue: ChatTheme? = nil
}

private struct OpenChatAdaptiveEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ChatBrandKey: EnvironmentKey {
    static let defaultValue = OpenChatBrandConfig.default
}

private struct CapabilityViewRegistryKey: EnvironmentKey {
    static let defaultValue: CapabilityViewRegistry? = nil
}

extension EnvironmentValues {
    /// Theme tokens every OpenChatUI view reads colors, fonts, and radii from.
    public var chatTheme: ChatTheme {
        get { self[ChatThemeKey.self] ?? .defaultDark }
        set { self[ChatThemeKey.self] = newValue }
    }

    var customChatTheme: ChatTheme? {
        self[ChatThemeKey.self]
    }

    var isOpenChatEnvironmentAdaptive: Bool {
        get { self[OpenChatAdaptiveEnvironmentKey.self] }
        set { self[OpenChatAdaptiveEnvironmentKey.self] = newValue }
    }

    public var chatBrand: OpenChatBrandConfig {
        get { self[ChatBrandKey.self] }
        set { self[ChatBrandKey.self] = newValue }
    }

    /// Renderers registered by opt-in capability modules. `nil` means only fallbacks render.
    public var capabilityViewRegistry: CapabilityViewRegistry? {
        get { self[CapabilityViewRegistryKey.self] }
        set { self[CapabilityViewRegistryKey.self] = newValue }
    }
}

private struct OpenChatEnvironmentModifier: ViewModifier {
    let explicitTheme: ChatTheme?
    let brand: OpenChatBrandConfig
    let registry: CapabilityViewRegistry?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.customChatTheme) private var inheritedTheme
    @Environment(\.isOpenChatEnvironmentAdaptive) private var isInheritedAdaptive

    private var usesAdaptiveTheme: Bool {
        explicitTheme == nil && (inheritedTheme == nil || isInheritedAdaptive)
    }

    private var resolvedTheme: ChatTheme {
        if let explicitTheme { return explicitTheme }
        if let inheritedTheme, !isInheritedAdaptive { return inheritedTheme }
        return brand.theme(for: colorScheme)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.chatTheme, resolvedTheme)
            .environment(\.isOpenChatEnvironmentAdaptive, usesAdaptiveTheme)
            .environment(\.chatBrand, brand)
            .environment(\.capabilityViewRegistry, registry)
            .tint(resolvedTheme.accentColor)
            .preferredColorScheme(explicitTheme?.colorScheme)
            #if os(macOS)
            // Inputs sit on the theme's own surfaces, without the system's bezel.
            .textFieldStyle(.plain)
            #endif
    }
}

extension View {
    /// Applies a theme, brand, and registry to a subtree, including the matching system appearance.
    public func openChatEnvironment(theme: ChatTheme, brand: OpenChatBrandConfig, registry: CapabilityViewRegistry?) -> some View {
        modifier(OpenChatEnvironmentModifier(explicitTheme: theme, brand: brand, registry: registry))
    }

    /// Applies the environment from a full configuration.
    /// When `configuration.theme` is `nil`, the theme automatically follows the system color scheme
    /// using `configuration.brand.lightTheme` and `configuration.brand.darkTheme`.
    @MainActor
    public func openChatEnvironment(_ configuration: OpenChatConfiguration) -> some View {
        modifier(OpenChatEnvironmentModifier(
            explicitTheme: configuration.theme,
            brand: configuration.brand,
            registry: configuration.registry
        ))
    }
}
