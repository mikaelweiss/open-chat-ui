import Foundation
import SwiftUI

/// Plain-language names for approval policies, as the Connectors pages show them.
enum ConnectorPolicyText {
    static func label(for policy: ApprovalPolicy) -> String {
        switch policy {
        case .never: return "Never"
        case .ask: return "Ask each time"
        case .alwaysAllow: return "Always"
        }
    }

    /// Tool-level wording: "Blocked", "Needs approval", "Always allow".
    static func toolTitle(for policy: ApprovalPolicy) -> String {
        switch policy {
        case .never: return "Blocked"
        case .ask: return "Needs approval"
        case .alwaysAllow: return "Always allow"
        }
    }

    static func toolValue(for policy: ApprovalPolicy) -> String {
        switch policy {
        case .never: return "Blocked"
        case .ask: return "Ask"
        case .alwaysAllow: return "Always"
        }
    }

    static func toolSummary(for policy: ApprovalPolicy, assistantName: String) -> String {
        switch policy {
        case .never: return "\(assistantName) can't use this tool."
        case .ask: return "\(assistantName) asks before each use."
        case .alwaysAllow: return "\(assistantName) uses this tool without asking."
        }
    }

    /// The person's choice for one kind of tool, else the matching capability's default, else Ask.
    @MainActor
    static func currentPolicy(for connector: ConnectorDescriptor, readOnly: Bool, configuration: OpenChatConfiguration) -> ApprovalPolicy {
        let access = configuration.preferences.access(forConnector: connector.id)
        if let chosen = readOnly ? access?.read : access?.write { return chosen }
        return capability(for: connector, configuration: configuration)?.defaultApprovalPolicy ?? .ask
    }

    @MainActor
    static func capability(for connector: ConnectorDescriptor, configuration: OpenChatConfiguration) -> (any ChatCapability)? {
        configuration.capabilities.first { $0.id == connector.id }
    }

    /// Whether the connector has tools that only read, and tools that change or send data.
    @MainActor
    static func toolKinds(for connector: ConnectorDescriptor, configuration: OpenChatConfiguration) -> (reads: Bool, writes: Bool) {
        let tools = capability(for: connector, configuration: configuration)?.tools ?? []
        guard !tools.isEmpty else { return (true, true) }
        return (tools.contains(where: \.isReadOnly), tools.contains(where: { !$0.isReadOnly }))
    }

    /// "Read and write", "Read only", "Write only", or "Never" for the Connectors list.
    @MainActor
    static func accessSummary(for connector: ConnectorDescriptor, configuration: OpenChatConfiguration) -> String {
        let kinds = toolKinds(for: connector, configuration: configuration)
        let canRead = kinds.reads && currentPolicy(for: connector, readOnly: true, configuration: configuration) != .never
        let canWrite = kinds.writes && currentPolicy(for: connector, readOnly: false, configuration: configuration) != .never
        switch (canRead, canWrite) {
        case (true, true): return "Read and write"
        case (true, false): return kinds.writes ? "Read only" : "Read"
        case (false, true): return kinds.reads ? "Write only" : "Write"
        case (false, false): return "Never"
        }
    }

    /// The shared policy of every tool on a remote server, or "Custom" when they differ.
    static func allToolsValue(for connector: ConnectorDescriptor) -> String {
        let policies = Set(connector.toolPolicies.map(\.policy))
        guard policies.count == 1, let only = policies.first else { return "Custom" }
        return toolValue(for: only)
    }
}

/// "Connectors" sheet: discovery, on-device connectors with their access, and remote servers with
/// their tool counts. The + in the bar adds a custom connector when the app supports it.
struct ConnectorsSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @State private var isAddingCustom = false

    private var preferences: ChatPreferences { configuration.preferences }

    private func connectors(_ kind: ConnectorDescriptor.Kind) -> [ConnectorDescriptor] {
        preferences.connectors.filter { $0.kind == kind }
    }

    var body: some View {
        @Bindable var preferences = self.preferences
        OpenChatSheet(title: "Connectors") {
            OpenChatSheetSection(footer: configuration.features.connectorDiscovery ? nil : "Connector discovery isn't available in this app.") {
                OpenChatSheetRow(
                    systemImage: "sparkle.magnifyingglass",
                    title: "Connector discovery",
                    subtitle: "\(brand.assistantName) suggests connectors that could help with a request."
                ) {
                    Toggle("Connector discovery", isOn: $preferences.isConnectorDiscoveryEnabled)
                        .labelsHidden()
                        .disabled(!configuration.features.connectorDiscovery)
                }
                .navigationDestination(for: String.self) { connectorID in
                    ConnectorDetailView(connectorID: connectorID, session: session, configuration: configuration)
                }
            }

            connectorSection("On this device", connectors: connectors(.appleFramework), emptyText: "No on-device connectors are set up in this app.")

            if !connectors(.builtIn).isEmpty {
                connectorSection("Built in", connectors: connectors(.builtIn), emptyText: nil)
            }

            connectorSection(nil, connectors: connectors(.remoteMCP), emptyText: configuration.onAddCustomConnector == nil ? nil : "No remote servers yet. Add one with +.")
        } trailing: {
            if configuration.onAddCustomConnector != nil {
                Button {
                    isAddingCustom = true
                } label: {
                    Label("Add custom connector", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isAddingCustom) {
            AddCustomConnectorSheet(configuration: configuration)
                .openChatEnvironment(configuration)
                .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private func connectorSection(_ title: String?, connectors: [ConnectorDescriptor], emptyText: String?) -> some View {
        if connectors.isEmpty {
            if let emptyText {
                OpenChatSheetSection(title) {
                    OpenChatSheetRow(title: emptyText)
                }
            }
        } else {
            OpenChatSheetSection(title) {
                ForEach(connectors, id: \.id) { connector in
                    NavigationLink(value: connector.id) {
                        OpenChatSheetRow(systemImage: connector.systemImage, title: connector.displayName) {
                            trailingValue(for: connector)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func trailingValue(for connector: ConnectorDescriptor) -> some View {
        switch connector.kind {
        case .remoteMCP:
            Text("\(connector.toolPolicies.count)")
                .font(theme.captionFont.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(theme.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(theme.accentColor.opacity(0.16), in: Capsule())
                .accessibilityLabel(connector.toolPolicies.count == 1 ? "1 tool" : "\(connector.toolPolicies.count) tools")
        case .builtIn, .appleFramework:
            Text(ConnectorPolicyText.accessSummary(for: connector, configuration: configuration))
                .font(theme.bodyFont)
                .foregroundStyle(theme.mutedTextColor)
        }
    }
}

/// One connector. On-device and built-in connectors get read and write access choices; remote
/// servers get their address, an All tools choice, and a page per tool.
struct ConnectorDetailView: View {
    let connectorID: String
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @State private var didCopyURL = false

    private var connector: ConnectorDescriptor? {
        configuration.preferences.connectors.first { $0.id == connectorID }
    }

    var body: some View {
        OpenChatSheet(title: connector?.displayName ?? "Connector", isPushed: true) {
            if let connector {
                switch connector.kind {
                case .builtIn, .appleFramework:
                    deviceAccess(connector)
                case .remoteMCP:
                    remoteServer(connector)
                }
            } else {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: "This connector was removed.")
                }
            }
        }
    }

    @ViewBuilder
    private func deviceAccess(_ connector: ConnectorDescriptor) -> some View {
        let kinds = ConnectorPolicyText.toolKinds(for: connector, configuration: configuration)
        if kinds.reads {
            accessSection(connector, readOnly: true, title: "Allow read access", footer: kinds.writes ? nil : connector.summary)
        }
        if kinds.writes {
            accessSection(connector, readOnly: false, title: "Allow write access", footer: connector.summary)
        }
    }

    private func accessSection(_ connector: ConnectorDescriptor, readOnly: Bool, title: String, footer: String?) -> some View {
        let current = ConnectorPolicyText.currentPolicy(for: connector, readOnly: readOnly, configuration: configuration)
        return OpenChatSheetSection(title, footer: footer) {
            ForEach([ApprovalPolicy.never, .ask, .alwaysAllow], id: \.self) { policy in
                Button {
                    var access = configuration.preferences.access(forConnector: connector.id) ?? ConnectorAccess()
                    if readOnly { access.read = policy } else { access.write = policy }
                    configuration.preferences.connectorAccess[connector.id] = access
                    applyPolicies()
                } label: {
                    OpenChatSheetRow(title: ConnectorPolicyText.label(for: policy)) {
                        SelectionCheckmark(isSelected: policy == current)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func remoteServer(_ connector: ConnectorDescriptor) -> some View {
        if let url = connector.serverURL {
            OpenChatSheetSection(footer: connector.summary.isEmpty ? nil : connector.summary) {
                OpenChatSheetRow(title: "Connector URL", subtitle: url.absoluteString) {
                    Button {
                        OpenChatPasteboard.copy(url.absoluteString)
                        didCopyURL = true
                    } label: {
                        Image(systemName: didCopyURL ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(theme.mutedTextColor)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(didCopyURL ? "Copied" : "Copy address")
                }
            }
        }
        if connector.toolPolicies.isEmpty {
            OpenChatSheetSection {
                OpenChatSheetRow(title: "This server hasn't listed any tools.")
            }
        } else {
            OpenChatSheetSection {
                NavigationLink {
                    ToolPolicyPage(title: "All tools", current: Set(connector.toolPolicies.map(\.policy)).count == 1 ? connector.toolPolicies.first?.policy : nil) { policy in
                        for tool in connector.toolPolicies {
                            configuration.preferences.setToolPolicy(policy, connectorID: connector.id, toolName: tool.toolName)
                        }
                        applyPolicies()
                    }
                } label: {
                    OpenChatSheetRow(title: "All tools") {
                        value(ConnectorPolicyText.allToolsValue(for: connector))
                    }
                }
            }
            OpenChatSheetSection("Tools") {
                ForEach(connector.toolPolicies, id: \.id) { tool in
                    NavigationLink {
                        ToolPolicyPage(title: tool.displayName, current: currentToolPolicy(connector: connector, tool: tool)) { policy in
                            configuration.preferences.setToolPolicy(policy, connectorID: connector.id, toolName: tool.toolName)
                            applyPolicies()
                        }
                    } label: {
                        OpenChatSheetRow(systemImage: connector.systemImage, title: tool.displayName) {
                            value(ConnectorPolicyText.toolValue(for: currentToolPolicy(connector: connector, tool: tool)))
                        }
                    }
                }
            }
        }
    }

    private func currentToolPolicy(connector: ConnectorDescriptor, tool: ConnectorToolPolicy) -> ApprovalPolicy {
        configuration.preferences.connectors.first { $0.id == connector.id }?.policy(forTool: tool.toolName) ?? tool.policy
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(theme.bodyFont)
            .foregroundStyle(theme.mutedTextColor)
    }

    private func applyPolicies() {
        session.capabilities = configuration.makeCapabilityRegistry()
    }
}

/// Blocked, Needs approval, or Always allow for one tool or all of a server's tools. Picking one goes back.
private struct ToolPolicyPage: View {
    let title: String
    /// `nil` when the tools it covers don't share one policy.
    let current: ApprovalPolicy?
    let onSelect: (ApprovalPolicy) -> Void

    @Environment(\.chatBrand) private var brand
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        OpenChatSheet(title: title, isPushed: true) {
            OpenChatSheetSection {
                ForEach([ApprovalPolicy.never, .ask, .alwaysAllow], id: \.self) { policy in
                    Button {
                        onSelect(policy)
                        dismiss()
                    } label: {
                        OpenChatSheetRow(
                            title: ConnectorPolicyText.toolTitle(for: policy),
                            subtitle: ConnectorPolicyText.toolSummary(for: policy, assistantName: brand.assistantName)
                        ) {
                            SelectionCheckmark(isSelected: policy == current)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Registers a remote MCP server through the host's handler.
struct AddCustomConnectorSheet: View {
    let configuration: OpenChatConfiguration

    @Environment(\.dismiss) private var dismiss
    @Environment(\.chatTheme) private var theme
    @State private var name = ""
    @State private var address = ""
    @State private var isAdding = false
    @State private var errorText: String?

    private var url: URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }

    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && url != nil && !isAdding
    }

    var body: some View {
        OpenChatSheet(title: "Add custom connector") {
            SheetTextInput(label: "Name", prompt: "Team wiki", text: $name)
            SheetTextInput(label: "Server address", prompt: "https://example.com/mcp", text: $address, footer: errorText ?? "Only HTTPS addresses are supported.")
                .openChatURLInput()
            SheetPrimaryButton(title: isAdding ? "Adding..." : "Add", isEnabled: canAdd) {
                add()
            }
        }
    }

    private func add() {
        guard let url, let handler = configuration.onAddCustomConnector else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        isAdding = true
        errorText = nil
        Task {
            do {
                let connector = try await handler(trimmedName, url)
                configuration.preferences.connectors.removeAll { $0.id == connector.id }
                configuration.preferences.connectors.append(connector)
                isAdding = false
                dismiss()
            } catch {
                OpenChatLog(category: "UI.Connectors").error("Adding connector failed: \(ChatError.wrap(error).diagnosticMessage)")
                isAdding = false
                errorText = "Couldn't add this connector. Check the address and try again."
            }
        }
    }
}
