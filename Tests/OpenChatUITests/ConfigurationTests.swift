import Foundation
import SwiftUI
import Testing
@testable import OpenChatUI

@Suite("Brand configuration")
struct BrandConfigurationTests {
    @Test("Brand mark sources round-trip through the stored name", arguments: [
        OpenChatBrandMarkSource.starburst,
        .symbol("sparkle"),
        .symbol("leaf"),
        .asset("Logo")
    ])
    func markRoundTrip(source: OpenChatBrandMarkSource) {
        var brand = OpenChatBrandConfig()
        brand.mark = source
        #expect(brand.mark == source)
    }

    @Test("The model layer's default mark and blank names mean the built-in starburst")
    func defaultMark() {
        #expect(OpenChatBrandConfig().mark == .starburst)
        #expect(OpenChatBrandMarkSource(storedName: "  ") == .starburst)
        #expect(OpenChatBrandMarkSource(storedName: "leaf") == .symbol("leaf"))
    }

    @Test("Default copy resolves to time-of-day greeting, Ask <Assistant>, and the Incognito notice")
    func resolvedDefaults() throws {
        let brand = OpenChatBrandConfig(assistantName: "Juniper")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let lateNight = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 1)))
        #expect(brand.resolvedGreeting(at: lateNight, calendar: calendar) == "It's a late-night jam session.")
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
}

private struct PolicyCapability: ChatCapability {
    var id: String
    var displayName = "Test"
    var systemImage = "hammer"
    var toolNames: [String]
    var defaultApprovalPolicy: ApprovalPolicy

    var tools: [ChatToolDefinition] {
        toolNames.map { ChatToolDefinition(name: $0, description: $0) }
    }

    func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        CapabilityResult(output: "{}")
    }
}

@Suite("Connector and permission policies")
struct PolicyTests {
    private let capabilities: [any ChatCapability] = [
        PolicyCapability(id: "connectors.reminders", toolNames: ["create_reminder", "list_reminders"], defaultApprovalPolicy: .ask),
        PolicyCapability(id: "cards.weather", toolNames: ["get_weather"], defaultApprovalPolicy: .alwaysAllow),
        PolicyCapability(id: "connectors.health", toolNames: ["read_steps"], defaultApprovalPolicy: .ask)
    ]

    private func registry(
        connectors: [ConnectorDescriptor] = [],
        policies: [String: ApprovalPolicy] = [:],
        mode: PermissionMode = .auto
    ) -> CapabilityRegistry {
        var registry = CapabilityRegistry(capabilities)
        ChatPreferences.applyPolicies(to: &registry, capabilities: capabilities, connectors: connectors, connectorPolicies: policies, permissionMode: mode)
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
        let result = registry(connectors: [reminders], policies: ["connectors.reminders": .alwaysAllow])
        #expect(result.policy(forTool: "create_reminder") == .alwaysAllow)
        #expect(result.policy(forTool: "list_reminders") == .alwaysAllow)
        #expect(result.policy(forTool: "read_steps") == .ask)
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
        let result = registry(connectors: [health], policies: ["connectors.health": .never], mode: .ask)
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
}
