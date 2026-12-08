import SwiftUI

private struct ChatThemeKey: EnvironmentKey {
    static let defaultValue = ChatTheme.defaultDark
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
        get { self[ChatThemeKey.self] }
        set { self[ChatThemeKey.self] = newValue }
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

extension View {
    /// Applies a theme, brand, and registry to a subtree, including the matching system appearance.
    public func openChatEnvironment(theme: ChatTheme, brand: OpenChatBrandConfig, registry: CapabilityViewRegistry?) -> some View {
        environment(\.chatTheme, theme)
            .environment(\.chatBrand, brand)
            .environment(\.capabilityViewRegistry, registry)
            .tint(theme.accentColor)
            .preferredColorScheme(theme.colorScheme)
    }

    /// Applies the environment from a full configuration.
    @MainActor
    public func openChatEnvironment(_ configuration: OpenChatConfiguration) -> some View {
        openChatEnvironment(theme: configuration.theme, brand: configuration.brand, registry: configuration.registry)
    }
}
