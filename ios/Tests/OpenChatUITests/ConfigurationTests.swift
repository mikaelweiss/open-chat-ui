import Foundation
import SwiftUI
import Testing
@testable import OpenChatUI

@Suite("Brand configuration")
struct BrandConfigurationTests {
    @Test("Brand mark sources round-trip through the stored name", arguments: [
        OpenChatBrandMarkSource.none,
        .symbol("sparkle"),
        .symbol("leaf"),
        .asset("Logo")
    ])
    func markRoundTrip(source: OpenChatBrandMarkSource) {
        var brand = OpenChatBrandConfig()
        brand.mark = source
        #expect(brand.mark == source)
    }

    @Test("Default brand mark is leaf and blank names show no logo")
    func defaultMark() {
        #expect(OpenChatBrandConfig().mark == .symbol("leaf"))
        #expect(OpenChatBrandMarkSource(storedName: "  ") == .none)
        #expect(OpenChatBrandMarkSource(storedName: "none") == .none)
        #expect(OpenChatBrandMarkSource(storedName: "leaf") == .symbol("leaf"))
    }

    @Test("Default copy resolves to time-of-day greeting, Ask <Assistant>, and the Incognito notice")
    func resolvedDefaults() throws {
        let brand = OpenChatBrandConfig(assistantName: "Juniper")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9)))
        let afternoon = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 14)))
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 20)))
        #expect(brand.resolvedGreeting(at: morning, calendar: calendar) == "Good morning.")
        #expect(brand.resolvedGreeting(at: afternoon, calendar: calendar) == "Good afternoon.")
        #expect(brand.resolvedGreeting(at: evening, calendar: calendar) == "Good evening.")
        #expect(brand.resolvedComposerPlaceholder == "Ask Juniper")
        #expect(brand.resolvedIncognitoNotice == "Incognito sessions stay out of your history, memory, and search.")
    }

    @Test("Custom copy is shown verbatim")
    func customCopy() {
        let brand = OpenChatBrandConfig(greeting: "Ready when you are.", composerPlaceholder: "Message the team", incognitoNotice: "Not saved.")
        #expect(brand.resolvedGreeting() == "Ready when you are.")
        #expect(brand.resolvedComposerPlaceholder == "Message the team")
        #expect(brand.resolvedIncognitoNotice == "Not saved.")
    }

    @Test("Every hour maps to a greeting", arguments: Array(0..<24))
    func greetingCoversDay(hour: Int) {
        #expect(!OpenChatGreeting.timeOfDay(hour: hour).isEmpty)
    }

    @Test("The default dark theme asks for the dark system appearance; the light theme does not")
    func appearance() {
        #expect(ChatTheme.defaultDark.prefersDarkAppearance)
        #expect(!ChatTheme.defaultLight.prefersDarkAppearance)
    }

    @Test("Brand resolves light and dark themes from the system color scheme")
    func brandResolvesColorScheme() {
        var customDark = ChatTheme.defaultDark
        customDark.colors.accent = .hex("#3B82F6")
        var customLight = ChatTheme.defaultLight
        customLight.colors.accent = .hex("#2563EB")

        let brand = OpenChatBrandConfig(darkTheme: customDark, lightTheme: customLight)
        #expect(brand.theme(for: .dark) == customDark)
        #expect(brand.theme(for: .light) == customLight)
    }

    @Test("Configuration follows system appearance when theme is nil and pins it when explicitly set")
    @MainActor
    func configurationThemeResolution() {
        let endpoint = ChatEndpoint.openAI(auth: .apiKey("test"), model: "test-model")
        var customDark = ChatTheme.defaultDark
        customDark.colors.accent = .hex("#3B82F6")
        var customLight = ChatTheme.defaultLight
        customLight.colors.accent = .hex("#2563EB")
        var pinned = ChatTheme.defaultDark
        pinned.colors.accent = .hex("#10B981")

        let brand = OpenChatBrandConfig(darkTheme: customDark, lightTheme: customLight)

        let adaptive = OpenChatConfiguration(endpoint: endpoint, brand: brand)
        #expect(adaptive.theme == nil)
        #expect(adaptive.resolvedTheme(for: .dark) == customDark)
        #expect(adaptive.resolvedTheme(for: .light) == customLight)
        // Host `.environment(\.chatTheme, ...)` overrides adaptive mode, whereas inherited adaptive values still follow colorScheme.
        #expect(adaptive.resolvedTheme(for: .light, inherited: pinned, isAdaptive: false) == pinned)
        #expect(adaptive.resolvedTheme(for: .light, inherited: customDark, isAdaptive: true) == customLight)

        let explicit = OpenChatConfiguration(endpoint: endpoint, brand: brand, theme: pinned)
        #expect(explicit.theme == pinned)
        #expect(explicit.resolvedTheme(for: .dark) == pinned)
        #expect(explicit.resolvedTheme(for: .light) == pinned)
        #expect(explicit.resolvedTheme(for: .light, inherited: customLight, isAdaptive: false) == pinned)
    }
}

private struct PolicyCapability: ChatCapability {
    var id: String
    var displayName = "Test"
    var systemImage = "hammer"
    var toolNames: [String]
    var defaultApprovalPolicy: ApprovalPolicy
    var readOnlyNames: Set<String> = []

    var tools: [ChatToolDefinition] {
        toolNames.map { ChatToolDefinition(name: $0, description: $0, isReadOnly: readOnlyNames.contains($0)) }
    }

    func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        CapabilityResult(output: "{}")
    }
}

@Suite("Connector and permission policies")
struct PolicyTests {
    private let capabilities: [any ChatCapability] = [
        PolicyCapability(id: "connectors.reminders", toolNames: ["create_reminder", "list_reminders"], defaultApprovalPolicy: .ask, readOnlyNames: ["list_reminders"]),
        PolicyCapability(id: "cards.weather", toolNames: ["get_weather"], defaultApprovalPolicy: .alwaysAllow),
        PolicyCapability(id: "connectors.health", toolNames: ["read_steps"], defaultApprovalPolicy: .ask)
    ]

    private func registry(
        connectors: [ConnectorDescriptor] = [],
        access: [String: ConnectorAccess] = [:],
        mode: PermissionMode = .auto
    ) -> CapabilityRegistry {
        var registry = CapabilityRegistry(capabilities)
        ChatPreferences.applyPolicies(to: &registry, capabilities: capabilities, connectors: connectors, connectorAccess: access, permissionMode: mode)
        return registry
    }

    @Test("Auto keeps each capability's default policy")
    func autoKeepsDefaults() {
        let result = registry()
        #expect(result.policy(forTool: "get_weather") == .alwaysAllow)
        #expect(result.policy(forTool: "create_reminder") == .ask)
    }

    @Test("A device connector's policy applies to every tool of the matching capability")
    func devicePolicy() {
        let reminders = ConnectorDescriptor(id: "connectors.reminders", displayName: "Reminders", summary: "", systemImage: "checklist", kind: .appleFramework)
        let result = registry(connectors: [reminders], access: ["connectors.reminders": ConnectorAccess(all: .alwaysAllow)])
        #expect(result.policy(forTool: "create_reminder") == .alwaysAllow)
        #expect(result.policy(forTool: "list_reminders") == .alwaysAllow)
        #expect(result.policy(forTool: "read_steps") == .ask)
    }

    @Test("Read access applies to read-only tools and write access to the rest")
    func readAndWriteAccess() {
        let reminders = ConnectorDescriptor(id: "connectors.reminders", displayName: "Reminders", summary: "", systemImage: "checklist", kind: .appleFramework)
        let result = registry(connectors: [reminders], access: ["connectors.reminders": ConnectorAccess(read: .alwaysAllow, write: .never)])
        #expect(result.policy(forTool: "list_reminders") == .alwaysAllow)
        #expect(result.policy(forTool: "create_reminder") == .never)

        let readOnly = registry(connectors: [reminders], access: ["connectors.reminders": ConnectorAccess(read: .never)])
        #expect(readOnly.policy(forTool: "list_reminders") == .never)
        #expect(readOnly.policy(forTool: "create_reminder") == .ask)
    }

    @Test("Remote server tool policies apply per tool")
    func remotePolicies() {
        let server = ConnectorDescriptor(
            id: "mcp.wiki",
            displayName: "Wiki",
            summary: "",
            systemImage: "server.rack",
            kind: .remoteMCP,
            toolPolicies: [ConnectorToolPolicy(toolName: "wiki_search", displayName: "Search", policy: .never)]
        )
        #expect(registry(connectors: [server]).policy(forTool: "wiki_search") == .never)
    }

    @Test("Ask tightens Always-allow tools to Ask and never loosens Never")
    func askMode() {
        let health = ConnectorDescriptor(id: "connectors.health", displayName: "Health", summary: "", systemImage: "heart", kind: .appleFramework)
        let result = registry(connectors: [health], access: ["connectors.health": ConnectorAccess(all: .never)], mode: .ask)
        #expect(result.policy(forTool: "get_weather") == .ask)
        #expect(result.policy(forTool: "create_reminder") == .ask)
        #expect(result.policy(forTool: "read_steps") == .never)
    }
}

/// Records renderer calls; a main-actor class so isolated renderer closures can capture it.
@MainActor
private final class CallLog {
    var entries: [String] = []
}

@MainActor
@Suite("CapabilityViewRegistry")
struct CapabilityViewRegistryTests {
    private final class StubContext: CapabilityViewContext {
        let conversationID = UUID()
        let isIncognito = false
        let theme = ChatTheme.defaultDark
        let brand = OpenChatBrandConfig.default
        func sendFollowUp(_ text: String) {}
        func presentSheet(title: String, content: AnyView) {}
        func openArtifact(_ artifact: ArtifactItem) {}
        func copyToClipboard(_ text: String) {}
        func share(_ item: CapabilityShareItem) {}
        func persistCardState(_ state: JSONValue, forKey key: String) {}
        func loadCardState(forKey key: String) -> JSONValue? { nil }
    }

    @Test("Card payloads are never handed to the web widget renderer")
    func kindRenderersOnlySeeArtifactsCapability() {
        let registry = CapabilityViewRegistry()
        let widgetCalls = CallLog()
        registry.registerArtifactRenderer(inlineWidget: { artifact, _ in
            widgetCalls.entries.append(artifact.id)
            return AnyView(EmptyView())
        })
        let context = StubContext()
        let weather = ArtifactItem(id: "weather", kind: .inlineWidget, title: "Weather", mimeType: "application/json", storage: .inline("{}"), capabilityID: CapabilityID.weather)
        let widget = ArtifactItem(id: "widget", kind: .inlineWidget, title: "Widget", mimeType: "text/html", storage: .inline("<p></p>"), capabilityID: CapabilityID.interactiveWidget)

        #expect(registry.artifactView(for: weather, context: context) == nil)
        #expect(registry.artifactView(for: widget, context: context) != nil)
        #expect(widgetCalls.entries == ["widget"])
    }

    @Test("Capability-specific artifact renderers win over kind renderers")
    func capabilityRendererWins() {
        let registry = CapabilityViewRegistry()
        let calls = CallLog()
        registry.registerArtifactRenderer(fileCard: { _, _ in calls.entries.append("file"); return AnyView(EmptyView()) })
        registry.registerArtifactView(capabilityID: CapabilityID.file) { _, _ in calls.entries.append("specific"); return AnyView(EmptyView()) }
        let file = ArtifactItem(kind: .file, title: "Data", mimeType: "text/csv", storage: .inline("a"), capabilityID: CapabilityID.file)
        _ = registry.artifactView(for: file, context: StubContext())
        #expect(calls.entries == ["specific"])
    }

    @Test("Later partial registrations keep earlier artifact renderers")
    func partialRegistration() {
        let registry = CapabilityViewRegistry()
        registry.registerArtifactRenderer(inlineWidget: { _, _ in AnyView(EmptyView()) })
        registry.registerArtifactRenderer(fileCard: { _, _ in AnyView(EmptyView()) })
        #expect(registry.artifactRenderers.inlineWidget != nil)
        #expect(registry.artifactRenderers.fileCard != nil)
        #expect(registry.artifactRenderers.fullScreen == nil)
    }

    @Test("ComposerOptions and MessageActionOptions default to full and allow opting out")
    @MainActor
    func composerAndMessageActionOptions() {
        let defaultConfig = OpenChatConfiguration(endpoint: .ollama(model: "test"))
        #expect(defaultConfig.composerOptions == .full)
        #expect(defaultConfig.messageActions == .full)

        let minimalConfig = OpenChatConfiguration(
            endpoint: .ollama(model: "test"),
            composerOptions: .minimal,
            messageActions: [.copy, .regenerate]
        )
        #expect(minimalConfig.composerOptions.isEmpty)
        #expect(minimalConfig.messageActions.contains(.copy))
        #expect(minimalConfig.messageActions.contains(.regenerate))
        #expect(!minimalConfig.messageActions.contains(.readAloud))
        #expect(!minimalConfig.messageActions.contains(.feedback))
    }
}
