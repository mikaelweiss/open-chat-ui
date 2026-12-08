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
    /// Changes whenever the root should be rebuilt from scratch.
    private(set) var buildID = UUID()
    var activeSheet: Sheet?
    /// Set when the person opens the sidebar from Incognito, so the shell opens with it showing.
    var opensSidebarAfterIncognito = false
    /// Set when the person picks a tab from Incognito, so the shell opens on that tab.
    var tabAfterIncognito: WorkspaceTab = .chats

    init(scenario: HarnessScenario) {
        self.scenario = scenario
        activeSheet = scenario == .live ? .live : nil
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

    @State private var build: HarnessBuild?

    var body: some View {
        ZStack {
            Color(chatColor: ScenarioFactory.brand.darkTheme.colors.canvas).ignoresSafeArea()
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
            case .live:
                NavigationStack {
                    LiveSettingsSheet(model: model)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// The chat for one build: the workspace shell, or the seeded Incognito chat until the person leaves it.
struct HarnessScenarioView: View {
    let build: HarnessBuild
    let model: HarnessModel

    var body: some View {
        if let incognito = build.incognitoSession, build.workspace.isIncognito {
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
            .openChatEnvironment(build.configuration)
        } else {
            let mock = build.scenario.mockScenario
            let isInitialLaunch = build.incognitoSession == nil
            ChatWorkspaceView(
                workspace: build.workspace,
                configuration: build.configuration,
                options: .full,
                isSidebarInitiallyOpen: mock.isSidebarOpen || model.opensSidebarAfterIncognito,
                initialTab: model.tabAfterIncognito,
                initialDraftAttachments: isInitialLaunch ? build.draftAttachments : [],
                initialDrawer: isInitialLaunch ? mock.openDrawer.map { ComposerDrawer($0) } : nil,
                initialSelectedPhotoIDs: isInitialLaunch ? build.selectedPhotoIDs : []
            )
        }
    }
}
