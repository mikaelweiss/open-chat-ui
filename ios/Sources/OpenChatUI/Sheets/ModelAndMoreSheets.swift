import SwiftUI

/// "Model" sheet: featured models with one-line descriptions, the selected model's effort levels,
/// and a More models page for the rest.
struct ModelSelectorSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme

    private var selectedModel: ModelDescriptor? { configuration.model(withID: session.configuration.model) }
    private var featured: [ModelDescriptor] { configuration.availableModels.filter(\.isFeatured) }
    private var others: [ModelDescriptor] { configuration.availableModels.filter { !$0.isFeatured } }

    var body: some View {
        OpenChatSheet(title: "Model") {
            OpenChatSheetSection {
                ModelRows(models: featured, session: session)
            }

            if let model = selectedModel, model.supportsReasoning, !model.reasoningEfforts.isEmpty {
                let current = ModelPicker.currentEffort(session: session, model: model)
                OpenChatSheetSection("Effort", footer: "Higher effort gives more thorough answers but takes longer.") {
                    ForEach(model.reasoningEfforts, id: \.self) { effort in
                        Button {
                            session.send(.setReasoningEffort(effort))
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
                                if let warning = model.effortWarnings[effort] {
                                    Label(warning, systemImage: "exclamationmark.triangle")
                                        .labelStyle(.titleAndIcon)
                                        .font(theme.captionFont.weight(.medium))
                                        .foregroundStyle(theme.warningColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(theme.warningColor.opacity(0.15), in: Capsule())
                                }
                                Spacer(minLength: 8)
                                SelectionCheckmark(isSelected: effort == current)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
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
                        OpenChatSheetRow(title: "More models")
                    }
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
        ForEach(models, id: \.id) { model in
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

/// "More" sheet: Research and Memory toggles, then Permission and Devices.
struct MoreOptionsSheet: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    private var unavailableFooter: String? {
        switch (configuration.features.research, configuration.features.memory) {
        case (false, false): return "Research and Memory aren't available in this app."
        case (false, true): return "Research isn't available in this app."
        case (true, false): return "Memory isn't available in this app."
        case (true, true): return nil
        }
    }

    private var deviceConnectorCount: Int {
        configuration.preferences.connectors.filter { $0.kind == .appleFramework }.count
    }

    var body: some View {
        @Bindable var preferences = configuration.preferences
        OpenChatSheet(title: "More") {
            OpenChatSheetSection(footer: unavailableFooter) {
                OpenChatSheetRow(systemImage: "doc.text.magnifyingglass", title: "Research") {
                    Toggle("Research", isOn: $preferences.isResearchEnabled)
                        .labelsHidden()
                        .disabled(!configuration.features.research)
                }
                OpenChatSheetRow(systemImage: "brain", title: "Memory") {
                    Toggle("Memory", isOn: $preferences.isMemoryEnabled)
                        .labelsHidden()
                        .disabled(!configuration.features.memory)
                }
            }

            OpenChatSheetSection {
                NavigationLink {
                    PermissionModePage(session: session, configuration: configuration)
                } label: {
                    OpenChatSheetRow(systemImage: "forward", title: "Permission") {
                        rowValue(preferences.permissionMode.displayName)
                    }
                }
                NavigationLink {
                    DevicesView(configuration: configuration)
                } label: {
                    OpenChatSheetRow(systemImage: "iphone", title: "Devices") {
                        rowValue(deviceConnectorCount == 0 ? "None" : "\(deviceConnectorCount)")
                    }
                }
            }
        }
    }

    private func rowValue(_ text: String) -> some View {
        Text(text)
            .font(theme.bodyFont)
            .foregroundStyle(theme.mutedTextColor)
    }
}

/// "Permission": how tools get approved, each choice with what it means.
private struct PermissionModePage: View {
    let session: ChatSession
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @Environment(\.dismiss) private var dismiss

    private func summary(_ mode: PermissionMode) -> String {
        switch mode {
        case .ask: return "\(brand.assistantName) asks before using any tool."
        case .auto: return "\(brand.assistantName) uses tools on its own and asks first only for tools set to Ask."
        }
    }

    var body: some View {
        OpenChatSheet(title: "Permission", isPushed: true) {
            OpenChatSheetSection {
                ForEach([PermissionMode.ask, .auto]) { mode in
                    Button {
                        configuration.preferences.permissionMode = mode
                        session.capabilities = configuration.makeCapabilityRegistry()
                        dismiss()
                    } label: {
                        OpenChatSheetRow(systemImage: mode.systemImage, title: mode.title, subtitle: summary(mode)) {
                            SelectionCheckmark(isSelected: configuration.preferences.permissionMode == mode)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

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
                    ForEach(deviceConnectors, id: \.id) { connector in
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
