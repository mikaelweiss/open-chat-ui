import SwiftUI

/// "Model" sheet: model list with one-line descriptions, then the Effort picker.
struct ModelSelectorSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme

    private var selectedModelID: String { session.configuration.model }

    private var selectedModel: ModelDescriptor? {
        configuration.model(withID: selectedModelID)
    }

    private var effortBinding: Binding<ReasoningEffort> {
        Binding(
            get: {
                let effort = session.configuration.reasoningEffort ?? .medium
                return effort == .none ? .low : effort
            },
            set: { session.send(.setReasoningEffort($0)) }
        )
    }

    var body: some View {
        SheetScaffold(title: "Model") {
            SheetSection {
                ForEach(Array(configuration.availableModels.enumerated()), id: \.element.id) { index, model in
                    if index > 0 { SheetDivider() }
                    Button {
                        session.send(.setModel(model.id))
                        if !model.supportsReasoning {
                            session.send(.setReasoningEffort(nil))
                        } else if session.configuration.reasoningEffort == nil, let effort = model.defaultReasoningEffort {
                            session.send(.setReasoningEffort(effort))
                        }
                    } label: {
                        SheetRow(title: model.displayName, subtitle: model.summary) {
                            SelectionCheckmark(isSelected: model.id == selectedModelID)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if selectedModel?.supportsReasoning ?? true {
                SheetSection("Effort", footer: "Higher effort thinks longer before answering.") {
                    Picker("Effort", selection: effortBinding) {
                        Text("Low").tag(ReasoningEffort.low)
                        Text("Medium").tag(ReasoningEffort.medium)
                        Text("High").tag(ReasoningEffort.high)
                    }
                    .pickerStyle(.segmented)
                    .padding(12)
                }
            }
        }
    }
}

/// "More" sheet: Research and Memory toggles, then Permission and Devices.
struct MoreOptionsSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    var body: some View {
        @Bindable var preferences = configuration.preferences
        NavigationStack {
            SheetScaffold(title: "More") {
                SheetSection {
                    SheetRow(
                        systemImage: "magnifyingglass.circle",
                        title: "Research",
                        subtitle: configuration.features.research ? "Searches more sources before answering." : "Not available in this app."
                    ) {
                        Toggle("Research", isOn: $preferences.isResearchEnabled)
                            .labelsHidden()
                            .disabled(!configuration.features.research)
                    }
                    SheetDivider()
                    SheetRow(
                        systemImage: "brain",
                        title: "Memory",
                        subtitle: configuration.features.memory ? "\(brand.assistantName) can use details from past chats." : "Not available in this app."
                    ) {
                        Toggle("Memory", isOn: $preferences.isMemoryEnabled)
                            .labelsHidden()
                            .disabled(!configuration.features.memory)
                    }
                }

                SheetSection {
                    SheetRow(
                        systemImage: "hand.raised",
                        title: "Permission",
                        subtitle: preferences.permissionMode == .auto ? "Tools follow their own settings." : "Ask before any tool runs."
                    ) {
                        Picker("Permission", selection: $preferences.permissionMode) {
                            ForEach(PermissionMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    SheetDivider()
                    NavigationLink {
                        DevicesView(configuration: configuration)
                    } label: {
                        SheetRow(systemImage: "iphone", title: "Devices", subtitle: "Connectors that use data on this device") {
                            DisclosureChevron()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onChange(of: preferences.permissionMode) {
            session.capabilities = configuration.makeCapabilityRegistry()
        }
    }
}

/// On-device connectors and their current permission.
struct DevicesView: View {
    let configuration: OpenChatConfiguration

    private var deviceConnectors: [ConnectorDescriptor] {
        configuration.preferences.connectors.filter { $0.kind == .appleFramework }
    }

    var body: some View {
        SheetScaffold(title: "Devices", isPushed: true) {
            if deviceConnectors.isEmpty {
                SheetSection {
                    SheetRow(title: "No device connectors", subtitle: "This app doesn't use data from this device.")
                }
            } else {
                SheetSection("On this device", footer: "Change permissions in Connectors.") {
                    ForEach(Array(deviceConnectors.enumerated()), id: \.element.id) { index, connector in
                        if index > 0 { SheetDivider() }
                        SheetRow(
                            systemImage: connector.systemImage,
                            title: connector.displayName,
                            subtitle: ConnectorPolicyText.label(for: ConnectorPolicyText.currentPolicy(for: connector, configuration: configuration))
                        )
                    }
                }
            }
        }
    }
}
