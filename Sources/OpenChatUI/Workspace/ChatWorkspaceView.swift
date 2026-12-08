import Foundation
import SwiftUI

/// Opt-in parts of the workspace shell.
public struct WorkspaceShellOptions: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Sliding sidebar with Pinned, Recents, search, and New chat.
    public static let sidebar = WorkspaceShellOptions(rawValue: 1 << 0)
    /// Incognito button on the empty chat.
    public static let incognito = WorkspaceShellOptions(rawValue: 1 << 1)
    /// Projects hub and project assignment.
    public static let projects = WorkspaceShellOptions(rawValue: 1 << 2)
    /// Bottom bar with Chats, Projects, Sessions, and Artifacts.
    public static let bottomBar = WorkspaceShellOptions(rawValue: 1 << 3)

    public static let full: WorkspaceShellOptions = [.sidebar, .incognito, .projects, .bottomBar]
}

public enum WorkspaceTab: String, Sendable, Hashable, CaseIterable, Identifiable {
    case chats
    case projects
    case sessions
    case artifacts

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chats: return "Chats"
        case .projects: return "Projects"
        case .sessions: return "Sessions"
        case .artifacts: return "Artifacts"
        }
    }

    public var systemImage: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right"
        case .projects: return "folder"
        case .sessions: return "clock.arrow.circlepath"
        case .artifacts: return "square.on.square"
        }
    }
}

/// The full app shell around `ChatView`: sidebar, Incognito, projects, and the optional bottom bar.
///
/// A thin projection over `ChatWorkspace`; every change goes through `ChatWorkspaceCommand`s.
public struct ChatWorkspaceView: View {
    private let workspace: ChatWorkspace
    private let configuration: OpenChatConfiguration
    private let options: WorkspaceShellOptions
    private let initialDraftAttachments: [ChatAttachment]
    private let initialDrawer: ComposerDrawer?
    private let initialSelectedPhotoIDs: [String]

    @State private var isSidebarOpen: Bool
    @State private var selectedTab: WorkspaceTab
    @State private var hasLoaded = false
    @State private var initialSessionID: ObjectIdentifier?

    public init(
        workspace: ChatWorkspace,
        configuration: OpenChatConfiguration,
        options: WorkspaceShellOptions = .full,
        isSidebarInitiallyOpen: Bool = false,
        initialTab: WorkspaceTab = .chats,
        initialDraftAttachments: [ChatAttachment] = [],
        initialDrawer: ComposerDrawer? = nil,
        initialSelectedPhotoIDs: [String] = []
    ) {
        self.workspace = workspace
        self.configuration = configuration
        self.options = options
        self.initialDraftAttachments = initialDraftAttachments
        self.initialDrawer = initialDrawer
        self.initialSelectedPhotoIDs = initialSelectedPhotoIDs
        _isSidebarOpen = State(initialValue: isSidebarInitiallyOpen && options.contains(.sidebar))
        _selectedTab = State(initialValue: initialTab)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.customChatTheme) private var inheritedTheme
    @Environment(\.isOpenChatEnvironmentAdaptive) private var isInheritedAdaptive

    private var theme: ChatTheme {
        configuration.resolvedTheme(for: colorScheme, inherited: inheritedTheme, isAdaptive: isInheritedAdaptive)
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            theme.canvasColor.ignoresSafeArea()

            mainContent
                .disabled(isSidebarOpen)

            if isSidebarOpen {
                theme.canvasColor.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture { closeSidebar() }
                    .transition(.opacity)
                    .accessibilityLabel("Close sidebar")
                    .accessibilityAddTraits(.isButton)

                WorkspaceSidebar(
                    workspace: workspace,
                    configuration: configuration,
                    options: options,
                    onClose: { closeSidebar() },
                    onOpenChat: {
                        selectedTab = .chats
                        closeSidebar()
                    }
                )
                .transition(.move(edge: .leading))
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onEnded { value in
                            if value.translation.width < -60 { closeSidebar() }
                        }
                )
            }
        }
        .animation(.snappy(duration: 0.3), value: isSidebarOpen)
        .task {
            guard !hasLoaded else { return }
            hasLoaded = true
            await workspace.load()
            if workspace.activeSession == nil {
                await workspace.perform(.newSession())
            }
            initialSessionID = workspace.activeSession.map { ObjectIdentifier($0) }
        }
        .openChatEnvironment(configuration)
    }

    @ViewBuilder
    private var mainContent: some View {
        switch selectedTab {
        case .chats:
            if let session = workspace.activeSession {
                ChatView(
                    session: session,
                    configuration: configuration,
                    shellChrome: ChatShellChrome(
                        workspace: workspace,
                        options: options,
                        openSidebar: { openSidebar() },
                        bottomBar: options.contains(.bottomBar) ? AnyView(bottomBar) : nil
                    ),
                    initialDraftAttachments: isInitialSession(session) ? initialDraftAttachments : [],
                    initialDrawer: isInitialSession(session) ? initialDrawer : nil,
                    initialSelectedPhotoIDs: isInitialSession(session) ? initialSelectedPhotoIDs : []
                )
                .id(ObjectIdentifier(session))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .projects:
            tabPage {
                ProjectsHubView(workspace: workspace, configuration: configuration) {
                    selectedTab = .chats
                }
            }
        case .sessions:
            tabPage {
                SessionsListView(workspace: workspace) {
                    selectedTab = .chats
                }
            }
        case .artifacts:
            tabPage {
                ArtifactsLibraryView(workspace: workspace) {
                    selectedTab = .chats
                }
            }
        }
    }

    /// Only the first session gets the launch-time draft, so Harness scenarios open in the right state.
    private func isInitialSession(_ session: ChatSession) -> Bool {
        initialSessionID.map { $0 == ObjectIdentifier(session) } ?? true
    }

    private func tabPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .safeAreaInset(edge: .top, spacing: 0) {
                if options.contains(.sidebar) {
                    HStack {
                        GlassEffectContainer {
                            GlassCircleButton(accessibilityLabel: "Open sidebar", action: { openSidebar() }) {
                                MenuBarsGlyph()
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if options.contains(.bottomBar) {
                    bottomBar
                }
            }
    }

    private var bottomBar: some View {
        WorkspaceBottomBar(selection: $selectedTab, showsProjects: options.contains(.projects))
    }

    private func openSidebar() {
        isSidebarOpen = true
    }

    private func closeSidebar() {
        isSidebarOpen = false
    }
}

/// Four icons on the canvas: Chats, Projects, Sessions, Artifacts. Only the selected tab sits in a pill.
public struct WorkspaceBottomBar: View {
    @Binding var selection: WorkspaceTab
    let showsProjects: Bool

    @Environment(\.chatTheme) private var theme

    /// Hosts that show a `ChatView` outside `ChatWorkspaceView`, such as a separate Incognito chat,
    /// can pass this bar as `ChatShellChrome.bottomBar`.
    public init(selection: Binding<WorkspaceTab>, showsProjects: Bool = true) {
        _selection = selection
        self.showsProjects = showsProjects
    }

    private var tabs: [WorkspaceTab] {
        WorkspaceTab.allCases.filter { showsProjects || $0 != .projects }
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let isSelected = selection == tab
                Button {
                    selection = tab
                } label: {
                    Image(systemName: tab.systemImage)
                        .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.primaryTextColor : theme.mutedTextColor)
                        .frame(width: 56, height: 38)
                        .background {
                            if isSelected {
                                Capsule().fill(theme.elevatedSurfaceColor)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 6)
        .background(theme.canvasColor, ignoresSafeAreaEdges: .bottom)
        .animation(.snappy(duration: 0.2), value: selection)
    }
}

/// Every saved chat, newest first.
struct SessionsListView: View {
    let workspace: ChatWorkspace
    let onOpen: () -> Void

    @Environment(\.chatTheme) private var theme

    private var conversations: [ChatConversation] {
        workspace.conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Sessions")
                    .font(theme.headlineFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .padding(.horizontal, 4)
                if conversations.isEmpty {
                    SheetSection {
                        SheetRow(title: "No chats yet.")
                    }
                } else {
                    SheetSection {
                        ForEach(Array(conversations.enumerated()), id: \.element.id) { index, conversation in
                            if index > 0 { SheetDivider() }
                            Button {
                                workspace.send(.selectSession(conversation.id))
                                onOpen()
                            } label: {
                                SheetRow(
                                    systemImage: conversation.isPinned ? "pin" : "bubble.left",
                                    title: conversation.title,
                                    subtitle: conversation.updatedAt.formatted(.relative(presentation: .named))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

/// Artifacts and files across every saved chat. Opening one switches to its chat.
struct ArtifactsLibraryView: View {
    let workspace: ChatWorkspace
    let onOpen: () -> Void

    @Environment(\.chatTheme) private var theme

    private struct Entry: Identifiable {
        let conversation: ChatConversation
        let artifact: ArtifactItem
        var id: String { artifact.id }
    }

    private var entries: [Entry] {
        workspace.conversations
            .flatMap { conversation in conversation.items.compactMap(\.artifact).map { Entry(conversation: conversation, artifact: $0) } }
            .sorted { $0.artifact.createdAt > $1.artifact.createdAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Artifacts")
                    .font(theme.headlineFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .padding(.horizontal, 4)
                let entries = self.entries
                if entries.isEmpty {
                    SheetSection {
                        SheetRow(title: "Artifacts and files from your chats show up here.")
                    }
                } else {
                    SheetSection {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SheetDivider() }
                            Button {
                                workspace.send(.selectSession(entry.conversation.id))
                                onOpen()
                            } label: {
                                SheetRow(
                                    systemImage: ArtifactExport.systemImage(for: entry.artifact),
                                    title: entry.artifact.title,
                                    subtitle: entry.conversation.title
                                ) {
                                    DisclosureChevron()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}
