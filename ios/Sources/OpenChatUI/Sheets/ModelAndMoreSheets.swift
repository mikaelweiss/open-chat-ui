import SwiftUI

/// "Model" sheet: featured models with one-line descriptions, then Effort and More models rows that
/// open their own pages.
struct ModelSelectorSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme

    private var selectedModelID: String { session.configuration.model }
    private var selectedModel: ModelDescriptor? { configuration.model(withID: selectedModelID) }
    private var featured: [ModelDescriptor] { configuration.availableModels.filter(\.isFeatured) }
    private var others: [ModelDescriptor] { configuration.availableModels.filter { !$0.isFeatured } }

    var body: some View {
        OpenChatSheet(title: "Model") {
            OpenChatSheetSection {
                ModelRows(models: featured, session: session)
            }

            if let model = selectedModel, model.supportsReasoning, !model.reasoningEfforts.isEmpty {
                OpenChatSheetSection {
                    NavigationLink {
                        EffortPage(session: session, model: model)
                    } label: {
                        OpenChatSheetRow(title: "Effort") {
                            HStack(spacing: 8) {
                                Text(ModelPicker.currentEffort(session: session, model: model).displayName)
                                    .font(theme.bodyFont)
                                    .foregroundStyle(theme.mutedTextColor)
                                DisclosureChevron()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if !others.isEmpty {
                OpenChatSheetSection {
                    NavigationLink {
                        OpenChatSheet(title: "More models", isPushed: true) {
                            OpenChatSheetSection {
                                ModelRows(models: others, session: session)
                            }
                        }
                    } label: {
                        OpenChatSheetRow(title: "More models") {
                            DisclosureChevron()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Selecting a model and reading its effort, shared by the Model, More models, and Effort pages.
enum ModelPicker {
    @MainActor
    static func select(_ model: ModelDescriptor, in session: ChatSession) {
        session.send(.setModel(model.id))
        guard model.supportsReasoning else {
            session.send(.setReasoningEffort(nil))
            return
        }
        if let current = session.configuration.reasoningEffort, model.reasoningEfforts.contains(current) { return }
        session.send(.setReasoningEffort(model.defaultReasoningEffort ?? model.reasoningEfforts.first))
    }

    /// The session's effort if this model accepts it, else the model's default.
    @MainActor
    static func currentEffort(session: ChatSession, model: ModelDescriptor) -> ReasoningEffort {
        if let effort = session.configuration.reasoningEffort, model.reasoningEfforts.contains(effort) {
            return effort
        }
        return model.defaultReasoningEffort ?? model.reasoningEfforts.first ?? .medium
    }
}

/// Model rows: name, description or notice, and a checkmark on the selected one.
private struct ModelRows: View {
    let models: [ModelDescriptor]
    let session: ChatSession

    var body: some View {
        ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
            if index > 0 { OpenChatSheetDivider() }
            Button {
                ModelPicker.select(model, in: session)
            } label: {
                OpenChatSheetRow(title: model.displayName, subtitle: model.notice ?? model.summary) {
                    SelectionCheckmark(isSelected: model.id == session.configuration.model)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

/// "Effort": the model's levels, its default marked Recommended. Picking one goes back.
private struct EffortPage: View {
    let session: ChatSession
    let model: ModelDescriptor

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let current = ModelPicker.currentEffort(session: session, model: model)
        OpenChatSheet(title: "Effort", isPushed: true) {
            OpenChatSheetSection(footer: "Higher effort gives more thorough answers but takes longer.") {
                ForEach(Array(model.reasoningEfforts.enumerated()), id: \.element) { index, effort in
                    if index > 0 { OpenChatSheetDivider() }
                    Button {
                        session.send(.setReasoningEffort(effort))
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            Text(effort.displayName)
                                .font(theme.bodyFont)
                                .foregroundStyle(theme.primaryTextColor)
                            if effort == model.defaultReasoningEffort {
                                Text("Recommended")
                                    .font(theme.captionFont.weight(.medium))
                                    .foregroundStyle(theme.secondaryTextColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(theme.elevatedSurfaceColor, in: Capsule())
                            }
                            Spacer(minLength: 8)
                            SelectionCheckmark(isSelected: effort == current)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
        OpenChatSheet(title: "More") {
                OpenChatSheetSection {
                    OpenChatSheetRow(
                        systemImage: "magnifyingglass.circle",
                        title: "Research",
                        subtitle: configuration.features.research ? "Searches more sources before answering." : "Not available in this app."
                    ) {
                        Toggle("Research", isOn: $preferences.isResearchEnabled)
                            .labelsHidden()
                            .disabled(!configuration.features.research)
                    }
                    OpenChatSheetDivider()
                    OpenChatSheetRow(
                        systemImage: "brain",
                        title: "Memory",
                        subtitle: configuration.features.memory ? "\(brand.assistantName) can use details from past chats." : "Not available in this app."
                    ) {
                        Toggle("Memory", isOn: $preferences.isMemoryEnabled)
                            .labelsHidden()
                            .disabled(!configuration.features.memory)
                    }
                }

                OpenChatSheetSection {
                    OpenChatSheetRow(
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
                    OpenChatSheetDivider()
                    NavigationLink {
                        DevicesView(configuration: configuration)
                    } label: {
                        OpenChatSheetRow(systemImage: "iphone", title: "Devices", subtitle: "Connectors that use data on this device") {
                            DisclosureChevron()
                        }
                    }
                    .buttonStyle(.plain)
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
        OpenChatSheet(title: "Devices", isPushed: true) {
            if deviceConnectors.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: "No device connectors", subtitle: "This app doesn't use data from this device.")
                }
            } else {
                OpenChatSheetSection("On this device", footer: "Change permissions in Connectors.") {
                    ForEach(Array(deviceConnectors.enumerated()), id: \.element.id) { index, connector in
                        if index > 0 { OpenChatSheetDivider() }
                        OpenChatSheetRow(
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
