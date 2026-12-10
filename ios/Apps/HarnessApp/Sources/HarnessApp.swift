import SwiftUI
import Observation
import OpenChatUI

@main
struct HarnessApp: App {
    @State private var model = HarnessModel(scenario: HarnessScenario.fromLaunchArguments())

    var body: some Scene {
        WindowGroup {
            HarnessRootView(model: model)
        }
    }
}

/// Which scenario is on screen and which Harness sheet is open. Presentation state only.
@MainActor
@Observable
final class HarnessModel {
    enum Sheet: String, Identifiable {
        case settings
        case live

        var id: String { rawValue }
    }

    private(set) var scenario: HarnessScenario
    private(set) var liveConnection: LiveConnection?
    /// Optional `--appearance light|dark` override. `nil` follows the system setting.
    var appearanceOverride: ColorScheme?
    /// Changes whenever the root should be rebuilt from scratch.
    private(set) var buildID = UUID()
    var activeSheet: Sheet?
    /// Set when the person opens the sidebar from Incognito, so the shell opens with it showing.
    var opensSidebarAfterIncognito = false
    /// Set when the person picks a tab from Incognito, so the shell opens on that tab.
    var tabAfterIncognito: WorkspaceTab = .chats

    init(scenario: HarnessScenario, appearanceOverride: ColorScheme? = HarnessModel.appearanceFromLaunchArguments()) {
        self.scenario = scenario
        self.appearanceOverride = appearanceOverride
        activeSheet = scenario == .live ? .live : nil
    }

    /// Each `--send "<text>"` sends a message after launch, one turn at a time, so recordings can
    /// capture full turns without touch input.
    static func messagesFromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> [String] {
        arguments.indices.compactMap { index in
            arguments[index] == "--send" && arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
    }

    static func value(after flag: String, in arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// `--sheet <name>` opens a chat sheet on launch, such as `summary` or `model`.
    static func sheetFromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> ChatInitialSheet? {
        guard let index = arguments.firstIndex(of: "--sheet"), arguments.indices.contains(index + 1) else { return nil }
        return ChatInitialSheet(rawValue: arguments[index + 1])
    }

    static func appearanceFromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> ColorScheme? {
        for (index, argument) in arguments.enumerated() {
            let value: String?
            if argument == "--appearance", arguments.indices.contains(index + 1) {
                value = arguments[index + 1]
            } else if argument.hasPrefix("--appearance=") {
                value = String(argument.dropFirst("--appearance=".count))
            } else {
                value = nil
            }
            if let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                if normalized == "light" { return .light }
                if normalized == "dark" { return .dark }
            }
        }
        return nil
    }

    func switchTo(_ scenario: HarnessScenario) {
        self.scenario = scenario
        opensSidebarAfterIncognito = false
        tabAfterIncognito = .chats
        buildID = UUID()
        activeSheet = scenario == .live && liveConnection == nil ? .live : nil
    }

    func connect(_ connection: LiveConnection) {
        liveConnection = connection
        scenario = .live
        buildID = UUID()
        activeSheet = nil
    }

    func useSampleData() {
        liveConnection = nil
        switchTo(.mock(.empty))
    }

    func openSettings() {
        activeSheet = .settings
    }
}

struct HarnessRootView: View {
    let model: HarnessModel

    @Environment(\.colorScheme) private var colorScheme
    @State private var build: HarnessBuild?

    private var theme: ChatTheme {
        ScenarioFactory.brand.theme(for: colorScheme)
    }

    var body: some View {
        ZStack {
            theme.canvasColor.ignoresSafeArea()
            if let build {
                HarnessScenarioView(build: build, model: model)
                    .id(model.buildID)
            } else {
                ProgressView()
            }
        }
        .task(id: model.buildID) {
            build = nil
            let made = await ScenarioFactory.make(
                scenario: model.scenario,
                live: model.liveConnection,
                onOpenSettings: { [model] in model.openSettings() }
            )
            // A newer scenario switch cancels this task; don't let the stale build win.
            guard !Task.isCancelled else { return }
            build = made
        }
        .sheet(item: Bindable(model).activeSheet) { sheet in
            switch sheet {
            case .settings:
                HarnessSettingsSheet(model: model)
                    .preferredColorScheme(model.appearanceOverride)
            case .live:
                NavigationStack {
                    LiveSettingsSheet(model: model)
                }
                .preferredColorScheme(model.appearanceOverride)
            }
        }
        .preferredColorScheme(model.appearanceOverride)
    }
}

/// The chat for one build: the workspace shell, or the seeded Incognito chat until the person leaves it.
struct HarnessScenarioView: View {
    let build: HarnessBuild
    let model: HarnessModel

    var body: some View {
        if let incognito = build.incognitoSession, build.workspace.isIncognito {
            NavigationStack {
                ChatView(
                    session: incognito,
                    configuration: build.configuration,
                    shellChrome: ChatShellChrome(
                        workspace: build.workspace,
                        options: .full,
                        openSidebar: { [model, workspace = build.workspace] in
                            model.opensSidebarAfterIncognito = true
                            workspace.send(.exitIncognito)
                        },
                        bottomBar: AnyView(WorkspaceBottomBar(selection: Binding(
                            get: { .chats },
                            set: { [model, workspace = build.workspace] tab in
                                guard tab != .chats else { return }
                                model.tabAfterIncognito = tab
                                workspace.send(.exitIncognito)
                            }
                        )))
                    )
                )
            }
            .openChatEnvironment(build.configuration)
        } else {
            let mock = build.scenario.mockScenario
            let isInitialLaunch = build.incognitoSession == nil
            ChatWorkspaceView(
                workspace: build.workspace,
                configuration: build.configuration,
                options: .full,
                isSidebarInitiallyOpen: (mock.isSidebarOpen && !ProcessInfo.processInfo.arguments.contains("--sidebar-closed")) || model.opensSidebarAfterIncognito,
                initialTab: isInitialLaunch ? (HarnessModel.value(after: "--tab").flatMap(WorkspaceTab.init(rawValue:)) ?? model.tabAfterIncognito) : model.tabAfterIncognito,
                initialDraftAttachments: isInitialLaunch ? build.draftAttachments : [],
                initialDrawer: isInitialLaunch ? mock.openDrawer.map { ComposerDrawer($0) } : nil,
                initialSelectedPhotoIDs: isInitialLaunch ? build.selectedPhotoIDs : [],
                initialSheet: isInitialLaunch ? HarnessModel.sheetFromLaunchArguments() : nil,
                initialArtifactID: isInitialLaunch ? HarnessModel.value(after: "--artifact") : nil
            )
            .task {
                guard isInitialLaunch else { return }
                if let title = HarnessModel.value(after: "--open-chat") {
                    try? await Task.sleep(for: .seconds(1))
                    if let conversation = build.workspace.conversations.first(where: { $0.title == title }) {
                        build.workspace.send(.selectSession(conversation.id))
                    }
                }
                for text in HarnessModel.messagesFromLaunchArguments() {
                    try? await Task.sleep(for: .seconds(1.5))
                    while build.workspace.activeSession?.isGenerating == true {
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                    build.workspace.activeSession?.send(.sendMessage(text: text))
                }
            }
        }
    }
}
