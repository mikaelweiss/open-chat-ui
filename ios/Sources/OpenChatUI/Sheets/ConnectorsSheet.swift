import Foundation
import SwiftUI

enum ConnectorPolicyText {
    static func label(for policy: ApprovalPolicy) -> String {
        switch policy {
        case .never: return "Never"
        case .ask: return "Ask each time"
        case .alwaysAllow: return "Always"
        }
    }

    static func shortLabel(for policy: ApprovalPolicy) -> String {
        switch policy {
        case .never: return "Never"
        case .ask: return "Ask"
        case .alwaysAllow: return "Always"
        }
    }

    /// The person's choice, else the matching capability's default, else Ask.
    @MainActor
    static func currentPolicy(for connector: ConnectorDescriptor, configuration: OpenChatConfiguration) -> ApprovalPolicy {
        if let chosen = configuration.preferences.policy(forConnector: connector.id) { return chosen }
        return configuration.capabilities.first { $0.id == connector.id }?.defaultApprovalPolicy ?? .ask
    }
}

/// "Connectors" sheet: discovery, on-device connectors, remote MCP servers, and Add custom connector.
struct ConnectorsSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @State private var isAddingCustom = false

    private var preferences: ChatPreferences { configuration.preferences }

    private func connectors(_ kind: ConnectorDescriptor.Kind) -> [ConnectorDescriptor] {
        preferences.connectors.filter { $0.kind == kind }
    }

    var body: some View {
        @Bindable var preferences = self.preferences
        OpenChatSheet(title: "Connectors") {
                OpenChatSheetSection(footer: configuration.features.connectorDiscovery
                    ? "Suggests connectors that could help with a request."
                    : "Connector discovery isn't available in this app.") {
                    OpenChatSheetRow(systemImage: "sparkle.magnifyingglass", title: "Connector discovery") {
                        Toggle("Connector discovery", isOn: $preferences.isConnectorDiscoveryEnabled)
                            .labelsHidden()
                            .disabled(!configuration.features.connectorDiscovery)
                    }
                }

                connectorSection("On this device", connectors: connectors(.appleFramework), emptyText: "No on-device connectors are set up in this app.")

                if !connectors(.builtIn).isEmpty {
                    connectorSection("Built in", connectors: connectors(.builtIn), emptyText: nil)
                }

                connectorSection("Remote servers", connectors: connectors(.remoteMCP), emptyText: "No remote servers added yet.")

                OpenChatSheetSection(footer: configuration.onAddCustomConnector == nil ? "Custom connectors aren't available in this app." : nil) {
                    Button {
                        isAddingCustom = true
                    } label: {
                        OpenChatSheetRow(systemImage: "plus", title: "Add custom connector")
                    }
                    .buttonStyle(.plain)
                    .disabled(configuration.onAddCustomConnector == nil)
                }
                .navigationDestination(for: String.self) { connectorID in
                    ConnectorDetailView(connectorID: connectorID, session: session, configuration: configuration)
                }
        }
        .sheet(isPresented: $isAddingCustom) {
            AddCustomConnectorSheet(configuration: configuration)
                .openChatEnvironment(configuration)
                .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private func connectorSection(_ title: String, connectors: [ConnectorDescriptor], emptyText: String?) -> some View {
        if connectors.isEmpty {
            if let emptyText {
                OpenChatSheetSection(title) {
                    OpenChatSheetRow(title: emptyText)
                }
            }
        } else {
            OpenChatSheetSection(title) {
                ForEach(Array(connectors.enumerated()), id: \.element.id) { index, connector in
                    if index > 0 { OpenChatSheetDivider() }
                    NavigationLink(value: connector.id) {
                        OpenChatSheetRow(systemImage: connector.systemImage, title: connector.displayName, subtitle: subtitle(for: connector)) {
                            DisclosureChevron()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func subtitle(for connector: ConnectorDescriptor) -> String {
        switch connector.kind {
        case .remoteMCP:
            let count = connector.toolPolicies.count
            return count == 1 ? "1 tool" : "\(count) tools"
        case .builtIn, .appleFramework:
            return ConnectorPolicyText.label(for: ConnectorPolicyText.currentPolicy(for: connector, configuration: configuration))
        }
    }
}

/// Permission for one connector: `Never / Ask each time / Always`, or per-tool for remote servers.
struct ConnectorDetailView: View {
    let connectorID: String
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme

    private var connector: ConnectorDescriptor? {
        configuration.preferences.connectors.first { $0.id == connectorID }
    }

    var body: some View {
        OpenChatSheet(title: connector?.displayName ?? "Connector", isPushed: true) {
            if let connector {
                Text(connector.summary)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryTextColor)
                    .padding(.horizontal, 4)

                switch connector.kind {
                case .builtIn, .appleFramework:
                    let current = ConnectorPolicyText.currentPolicy(for: connector, configuration: configuration)
                    OpenChatSheetSection("Permission") {
                        ForEach(Array([ApprovalPolicy.never, .ask, .alwaysAllow].enumerated()), id: \.element) { index, policy in
                            if index > 0 { OpenChatSheetDivider() }
                            Button {
                                configuration.preferences.connectorPolicies[connector.id] = policy
                                applyPolicies()
                            } label: {
                                OpenChatSheetRow(title: ConnectorPolicyText.label(for: policy)) {
                                    SelectionCheckmark(isSelected: policy == current)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                case .remoteMCP:
                    if connector.toolPolicies.isEmpty {
                        OpenChatSheetSection("Tools") {
                            OpenChatSheetRow(title: "This server hasn't listed any tools.")
                        }
                    } else {
                        OpenChatSheetSection("Tools") {
                            ForEach(Array(connector.toolPolicies.enumerated()), id: \.element.id) { index, tool in
                                if index > 0 { OpenChatSheetDivider() }
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(tool.displayName)
                                        .font(theme.bodyFont)
                                        .foregroundStyle(theme.primaryTextColor)
                                    Picker(tool.displayName, selection: toolBinding(connector: connector, tool: tool)) {
                                        Text("Always").tag(ApprovalPolicy.alwaysAllow)
                                        Text("Ask").tag(ApprovalPolicy.ask)
                                        Text("Never").tag(ApprovalPolicy.never)
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                        }
                    }
                }
            } else {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: "This connector was removed.")
                }
            }
        }
    }

    private func toolBinding(connector: ConnectorDescriptor, tool: ConnectorToolPolicy) -> Binding<ApprovalPolicy> {
        Binding(
            get: { configuration.preferences.connectors.first { $0.id == connector.id }?.policy(forTool: tool.toolName) ?? tool.policy },
            set: { policy in
                configuration.preferences.setToolPolicy(policy, connectorID: connector.id, toolName: tool.toolName)
                applyPolicies()
            }
        )
    }

    private func applyPolicies() {
        session.capabilities = configuration.makeCapabilityRegistry()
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
            VStack(alignment: .leading, spacing: 6) {
                SheetTextInput(label: "Server address", prompt: "https://example.com/mcp", text: $address)
                    .openChatURLInput()
                Text("Only HTTPS addresses are supported.")
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .padding(.horizontal, 4)
            }
            if let errorText {
                Text(errorText)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.destructiveColor)
                    .padding(.horizontal, 4)
            }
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
