import SwiftUI
import OpenChatUI

/// Harness settings: jump to any scenario in one tap, or set up a live endpoint.
struct HarnessSettingsSheet: View {
    let model: HarnessModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var theme: ChatTheme { ScenarioFactory.brand.theme(for: colorScheme) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LiveSettingsSheet(model: model)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Live endpoint and audio")
                                Text(model.liveConnection?.summary ?? "Using sample data")
                                    .font(.footnote)
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                        } icon: {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                    }
                }

                Section {
                    ForEach(HarnessScenario.allCases) { scenario in
                        Button {
                            model.switchTo(scenario)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: scenario.systemImage)
                                    .frame(width: 24)
                                    .foregroundStyle(theme.secondaryTextColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(scenario.title)
                                        .foregroundStyle(theme.primaryTextColor)
                                    Text("--scenario \(scenario.name)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(theme.mutedTextColor)
                                }
                                Spacer()
                                if scenario == model.scenario {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(theme.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(scenario == model.scenario ? .isSelected : [])
                    }
                } header: {
                    Text("Scenarios")
                } footer: {
                    Text("Switching reloads the app with that scenario's sample chats.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.canvasColor.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(theme.accentColor)
        .presentationDetents([.medium, .large])
    }
}
