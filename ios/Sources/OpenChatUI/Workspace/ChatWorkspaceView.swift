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
    /// Bottom bar with Chats, Projects, and Artifacts.
    public static let bottomBar = WorkspaceShellOptions(rawValue: 1 << 3)

    public static let full: WorkspaceShellOptions = [.sidebar, .incognito, .projects, .bottomBar]
}

public enum WorkspaceTab: String, Sendable, Hashable, CaseIterable, Identifiable {
    case chats
    case projects
    case artifacts

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chats: return "Chats"
        case .projects: return "Projects"
        case .artifacts: return "Artifacts"
        }
    }

    public var systemImage: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right"
        case .projects: return "folder"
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
    private let initialSheet: ChatInitialSheet?
    private let initialArtifactID: String?

    @State private var isSidebarOpen: Bool
    /// Horizontal travel of an in-progress sidebar drag, in points.
    @State private var sidebarDrag: CGFloat = 0
    /// Whether the current drag moves the sidebar; decided by the first movement.
    @State private var isSidebarDragHorizontal: Bool?

    /// How much of the chat stays visible beside the open sidebar.
    private static let sidebarPeek: CGFloat = 30
    /// The chat's corner radius once it has slid aside, so it reads as a card over the sidebar.
    private static let chatCornerRadius: CGFloat = 44
    /// Width of the leading strip that starts an open gesture.
    private static let sidebarEdgeWidth: CGFloat = 16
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
        initialSelectedPhotoIDs: [String] = [],
        initialSheet: ChatInitialSheet? = nil,
        initialArtifactID: String? = nil
    ) {
        self.workspace = workspace
        self.configuration = configuration
        self.options = options
        self.initialDraftAttachments = initialDraftAttachments
        self.initialDrawer = initialDrawer
        self.initialSelectedPhotoIDs = initialSelectedPhotoIDs
        self.initialSheet = initialSheet
        self.initialArtifactID = initialArtifactID
        _isSidebarOpen = State(initialValue: isSidebarInitiallyOpen && options.contains(.sidebar))
        _selectedTab = State(initialValue: initialTab)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.customChatTheme) private var inheritedTheme
    @Environment(\.isOpenChatEnvironmentAdaptive) private var isInheritedAdaptive

    private var theme: ChatTheme {
        configuration.resolvedTheme(for: colorScheme, inherited: inheritedTheme, isAdaptive: isInheritedAdaptive)
    }

    public var body: some View {
        GeometryReader { proxy in
            let sidebarWidth = max(0, proxy.size.width - Self.sidebarPeek)
            let progress = sidebarProgress(width: sidebarWidth)
            ZStack(alignment: .leading) {
                theme.canvasColor.ignoresSafeArea()

                if options.contains(.sidebar) {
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
                    .frame(width: sidebarWidth)
                    .overlay {
                        theme.canvasColor
                            .opacity(0.6 * (1 - progress))
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                    .accessibilityHidden(!isSidebarOpen)
                }

                mainContent
                    .background(theme.canvasColor.ignoresSafeArea())
                    .disabled(isSidebarOpen)
                    .overlay {
                        theme.canvasColor
                            .opacity(0.45 * progress)
                            .ignoresSafeArea()
                            .allowsHitTesting(isSidebarOpen)
                            .onTapGesture { closeSidebar() }
                            .accessibilityLabel("Close sidebar")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHidden(!isSidebarOpen)
                    }
                    .overlay(alignment: .leading) {
                        if options.contains(.sidebar) && !isSidebarOpen {
                            Color.clear
                                .frame(width: Self.sidebarEdgeWidth)
                                .contentShape(Rectangle())
                                .ignoresSafeArea()
                                .gesture(sidebarDragGesture(width: sidebarWidth))
                        }
                    }
                    .mask {
                        RoundedRectangle(cornerRadius: Self.chatCornerRadius * progress, style: .continuous)
                            .ignoresSafeArea()
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Self.chatCornerRadius * progress, style: .continuous)
                            .strokeBorder(theme.primaryTextColor.opacity(0.16 * progress), lineWidth: 1)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.4 * progress), radius: 18, x: -2)
                    .offset(x: sidebarWidth * progress)
            }
            .simultaneousGesture(sidebarDragGesture(width: sidebarWidth), including: isSidebarOpen ? .all : .none)
        }
        .task {
            guard !hasLoaded else { return }
            hasLoaded = true
            await workspace.load()
            if workspace.activeSession == nil {
                await workspace.perform(.newSession())
            }
            initialSessionID = workspace.activeSession.map { ObjectIdentifier($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // The first load already happened in `.task`; later activations pick up outside changes.
                guard hasLoaded else { return }
                Task { await workspace.refresh() }
            case .background:
                Task { await workspace.detachActiveSession() }
            default:
                break
            }
        }
        .onChange(of: workspace.selectedConversationID) { _, id in
            // Opening a chat from outside the shell, such as a push notification tap, shows it.
            guard id != nil else { return }
            selectedTab = .chats
            closeSidebar()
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
                    initialSelectedPhotoIDs: isInitialSession(session) ? initialSelectedPhotoIDs : [],
                    initialSheet: isInitialSession(session) ? initialSheet : nil,
                    initialArtifactID: isInitialSession(session) ? initialArtifactID : nil
                )
                .id(ObjectIdentifier(session))
                // A newly picked chat rides the closing slide instead of fading in over a blank frame.
                .transition(.identity)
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
        setSidebarOpen(true)
    }

    private func closeSidebar() {
        setSidebarOpen(false)
    }

    private func setSidebarOpen(_ isOpen: Bool) {
        withAnimation(.snappy(duration: 0.32)) {
            isSidebarOpen = isOpen
            sidebarDrag = 0
        }
    }

    /// 0 is closed and 1 is open, following the finger while a drag is in progress.
    private func sidebarProgress(width: CGFloat) -> CGFloat {
        guard width > 0 else { return isSidebarOpen ? 1 : 0 }
        return min(1, max(0, (isSidebarOpen ? 1 : 0) + sidebarDrag / width))
    }

    /// Follows horizontal drags and settles open or closed from where the drag would end.
    private func sidebarDragGesture(width: CGFloat) -> some Gesture {
        // Screen coordinates: the chat moves under the finger, so its own space would feed back and jitter.
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                if isSidebarDragHorizontal == nil {
                    isSidebarDragHorizontal = abs(value.translation.width) > abs(value.translation.height)
                }
                guard isSidebarDragHorizontal == true else { return }
                sidebarDrag = value.translation.width
            }
            .onEnded { value in
                defer { isSidebarDragHorizontal = nil }
                guard isSidebarDragHorizontal == true, width > 0 else {
                    setSidebarOpen(isSidebarOpen)
                    return
                }
                let predicted = (isSidebarOpen ? 1 : 0) + value.predictedEndTranslation.width / width
                setSidebarOpen(predicted > 0.5)
            }
    }
}

/// Three icons on the canvas: Chats, Projects, Artifacts. Only the selected tab sits in a pill.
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
                        .symbolVariant(.fill)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(isSelected ? theme.primaryTextColor : theme.mutedTextColor)
                        .frame(width: 66, height: 44)
                        .background {
                            if isSelected {
                                Capsule().fill(theme.elevatedSurfaceColor)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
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
