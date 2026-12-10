import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// A complete, embeddable chat screen: thread, composer, drawers, and sheets. Its buttons go in the
/// navigation bar, so embed it in a `NavigationStack`.
///
/// It is a thin projection over `ChatSession`. Every change to the conversation goes through
/// `ChatSessionCommand`s; this view only keeps presentation state such as open sheets.
public struct ChatView: View {
    private let session: ChatSession
    private let configuration: OpenChatConfiguration
    private let shellChrome: ChatShellChrome?

    @State private var screen: ChatScreenState
    @State private var context: ChatCapabilityContext
    @State private var greetingDate = Date()
    @State private var pendingArtifact: ArtifactItem?
    @State private var isKeyboardVisible = false
    /// Status bar plus navigation bar height, which the top fade covers.
    @State private var topBarHeight: CGFloat = 0
    /// Height of the shell's tab bar, reserved under the composer while the keyboard is down.
    @State private var shellBarHeight: CGFloat = 60
    private let initialSheet: ChatInitialSheet?
    private let initialArtifactID: String?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.customChatTheme) private var inheritedTheme
    @Environment(\.isOpenChatEnvironmentAdaptive) private var isInheritedAdaptive

    private var theme: ChatTheme {
        configuration.resolvedTheme(for: colorScheme, inherited: inheritedTheme, isAdaptive: isInheritedAdaptive)
    }

    private var brand: OpenChatBrandConfig {
        configuration.brand
    }

    /// - Parameters:
    ///   - shellChrome: Supplied by `ChatWorkspaceView`. Standalone embeds pass `nil`.
    ///   - initialDraftAttachments: Attachments to place in the composer, for demos and restoration.
    ///   - initialDrawer: Opens the camera or photos drawer on first appearance, for Harness scenarios.
    ///   - initialSelectedPhotoIDs: `previewPhotos` IDs already selected when the photos drawer first opens.
    ///   - initialSheet: Opens a sheet on first appearance, for Harness scenarios.
    ///   - initialArtifactID: Opens that artifact full screen on first appearance, for Harness scenarios.
    public init(
        session: ChatSession,
        configuration: OpenChatConfiguration,
        shellChrome: ChatShellChrome? = nil,
        initialDraftAttachments: [ChatAttachment] = [],
        initialDrawer: ComposerDrawer? = nil,
        initialSelectedPhotoIDs: [String] = [],
        initialSheet: ChatInitialSheet? = nil,
        initialArtifactID: String? = nil
    ) {
        self.session = session
        self.initialSheet = initialSheet
        self.initialArtifactID = initialArtifactID
        self.configuration = configuration
        self.shellChrome = shellChrome
        let screen = ChatScreenState(drawer: initialDrawer, draftAttachments: initialDraftAttachments, initialSelectedPhotoIDs: initialSelectedPhotoIDs)
        screen.sendConsent = configuration.sendConsent
        _screen = State(initialValue: screen)
        _context = State(initialValue: ChatCapabilityContext(session: session, screen: screen, configuration: configuration))
    }

    private var isEmpty: Bool {
        session.visibleItems.isEmpty && !session.isGenerating
    }

    private var showsShellBottomBar: Bool {
        guard shellChrome?.bottomBar != nil, screen.voiceMode == nil else { return false }
        return session.draft.isEmpty && screen.draftAttachments.isEmpty && screen.drawer == nil && !screen.isComposerFocused && !screen.isFindActive
    }

    public var body: some View {
        @Bindable var screen = self.screen
        ZStack {
            theme.canvasColor.ignoresSafeArea()
            if isEmpty {
                emptyState
            } else {
                MessageThreadView(session: session, screen: screen, configuration: configuration, context: context)
                    .overlay(alignment: .bottom) { scrollToBottomButton }
                topFade
            }
            if screen.voiceMode?.isMicMuted == true {
                Text("Microphone off")
                    .font(theme.captionFont.weight(.medium))
                    .foregroundStyle(theme.destructiveColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
        // Read here, where the bars still count: inside the fade, ignoring the safe area zeroes it.
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topBarHeight = $0 }
        .toolbar {
            ChatToolbar(session: session, screen: screen, shell: shellChrome, theme: theme, brand: brand, canShareLinks: configuration.sharing != nil)
        }
        .openChatInlineNavigationTitle()
        #if os(macOS)
        .navigationTitle(session.conversation.isEmpty ? brand.appName : session.conversation.title)
        #endif
        .alert(
            configuration.sendConsent?.title ?? "",
            isPresented: Binding(get: { screen.sendAwaitingConsent != nil }, set: { if !$0 { screen.sendAwaitingConsent = nil } }),
            presenting: screen.sendAwaitingConsent
        ) { send in
            Button("Cancel", role: .cancel) {}
            Button(configuration.sendConsent?.acceptTitle ?? "Accept") {
                configuration.sendConsent?.accept()
                send()
            }
            #if os(macOS)
            .keyboardShortcut(.defaultAction)
            #endif
        } message: { _ in
            Text(configuration.sendConsent?.message ?? "")
        }
        .tint(theme.primaryTextColor)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            bottomStack
                .openChatReadableColumn()
        }
        .overlay(alignment: .bottom) {
            // The tab bar stays at the bottom of the screen, under the keyboard, while the composer
            // rides above the keyboard.
            if showsShellBottomBar, let bar = shellChrome?.bottomBar {
                bar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shellBarHeight = $0 }
                    .transition(.opacity)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
        .openChatKeyboardVisibility($isKeyboardVisible)
        .sheet(item: $screen.activeSheet, onDismiss: { presentPendingArtifact() }) { sheet in
            sheetContent(sheet)
                .openChatEnvironment(configuration)
        }
        .openChatFullScreenCover(item: $screen.fullScreenArtifact) { artifact in
            fullScreenArtifact(artifact)
                .openChatEnvironment(configuration)
        }
        .fileImporter(isPresented: $screen.isFileImporterPresented, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            importFiles(result)
        }
        .overlay(alignment: .topTrailing) {
            // Anchors the Rename popover under the session menu in the navigation bar.
            Color.clear
                .frame(width: 44, height: 1)
                .padding(.trailing, 24)
                .popover(isPresented: $screen.isRenaming, arrowEdge: .top) {
                    RenamePopover(text: $screen.renameText, onCancel: { screen.isRenaming = false }) { name in
                        shellChrome?.workspace.send(.renameSession(session.conversation.id, name))
                        screen.show("Renamed to \(name)")
                        screen.isRenaming = false
                    }
                    .openChatEnvironment(configuration)
                }
                .accessibilityHidden(true)
        }
        .confirmationDialog("Delete this chat?", isPresented: $screen.isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                shellChrome?.workspace.send(.deleteSession(session.conversation.id))
            }
        } message: {
            Text("This can't be undone.")
        }
        .onChange(of: screen.removeFromProjectRequested) { _, requested in
            guard requested, let workspace = shellChrome?.workspace else { return }
            screen.removeFromProjectRequested = false
            assignProject(nil, in: workspace)
        }
        .onChange(of: screen.findQuery) { _, query in
            screen.find.update(session.search(query))
            screen.scrollTarget = screen.find.currentItemID
        }
        .onChange(of: screen.isFindActive) { _, isActive in
            if !isActive {
                screen.findQuery = ""
                screen.find.update([])
            }
        }
        .onAppear {
            context.theme = theme
        }
        .task(id: shellChrome?.pendingArtifactID) {
            // The chat being switched away from sees the request first and leaves it for the artifact's own chat.
            guard let artifactID = shellChrome?.pendingArtifactID,
                  let artifact = session.activityItems.first(where: { $0.id == artifactID }) else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            screen.fullScreenArtifact = artifact
            shellChrome?.clearPendingArtifact()
        }
        .task {
            guard initialSheet != nil || initialArtifactID != nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if let initialSheet {
                screen.activeSheet = sheet(for: initialSheet)
            } else if let initialArtifactID, let artifact = session.activityItems.first(where: { $0.id == initialArtifactID }) {
                screen.fullScreenArtifact = artifact
            }
        }
        .onChange(of: theme) { _, newTheme in
            context.theme = newTheme
        }
        .task {
            // Inside `ChatWorkspaceView` the workspace handles background runs.
            guard shellChrome == nil else { return }
            await session.perform(.resumeIfNeeded)
        }
        .onDisappear {
            screen.voiceMode?.end()
            screen.voiceMode = nil
        }
        .onChange(of: scenePhase) { _, phase in
            // The microphone stops when the app leaves the screen, so voice mode ends with it.
            guard phase == .background, let controller = screen.voiceMode else { return }
            screen.endedVoiceChat = EndedVoiceChat(duration: controller.end())
            screen.voiceMode = nil
        }
        .onChange(of: scenePhase) { _, phase in
            guard shellChrome == nil else { return }
            switch phase {
            case .active:
                Task { await session.perform(.resumeIfNeeded) }
            case .background:
                Task { await session.perform(.detach) }
            default:
                break
            }
        }
        .animation(.snappy, value: screen.isFindActive)
        .animation(.snappy, value: showsShellBottomBar)
        .openChatEnvironment(configuration)
    }

    /// Fades the thread out under the navigation bar so text and cards never clash with its buttons.
    private var topFade: some View {
        VStack(spacing: 0) {
            theme.canvasColor.opacity(0.92)
                .frame(height: topBarHeight)
            LinearGradient(colors: [theme.canvasColor.opacity(0.92), theme.canvasColor.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }

    // MARK: Empty state

    /// A scroll view even with nothing to scroll, so a downward swipe dismisses the keyboard here too.
    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 18) {
                if brand.mark != .none {
                    OpenChatBrandMark(size: 44)
                }
                Text(brand.resolvedGreeting(at: greetingDate))
                    .font(theme.greetingFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .onAppear { greetingDate = Date() }
    }

    // MARK: Bottom chrome

    @ViewBuilder
    private var scrollToBottomButton: some View {
        if screen.isScrolledUp && !screen.isFindActive {
            GlassCircleButton(systemImage: "arrow.down", size: 40, accessibilityLabel: "Scroll to bottom") {
                screen.scrollTarget = MessageThreadView.bottomID
            }
            .padding(.bottom, 10)
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
    }

    private var bottomStack: some View {
        VStack(spacing: 10) {
            if let ended = screen.endedVoiceChat, screen.voiceMode == nil {
                let reply = session.conversation.messages.last { $0.role == .assistant }
                VoiceChatEndedPill(duration: ended.duration, feedback: reply?.feedback) { feedback in
                    if let reply { session.send(.setFeedback(messageID: reply.id, feedback)) }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let notice = screen.notice {
                NoticeBanner(message: notice) { screen.notice = nil }
                    .padding(.horizontal, 24)
                    .transition(.scale(scale: 0.85).combined(with: .opacity).combined(with: .offset(y: 12)))
            }
            if screen.isFindActive {
                FindInSessionBar(screen: screen)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else if let call = session.pendingApprovals.first {
                ToolApprovalCardView(call: call, systemImage: approvalSystemImage(for: call), onStop: { session.send(.stopGeneration) }) { decision in
                    session.send(.resolveApproval(callID: call.callID, decision: decision))
                }
                .id(call.callID)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                ChatComposerView(
                    session: session,
                    screen: screen,
                    configuration: configuration,
                    canUseProjects: canUseProjects
                )
            }
            if showsShellBottomBar && !isKeyboardVisible {
                Color.clear
                    .frame(height: shellBarHeight)
                    .accessibilityHidden(true)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: screen.notice)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: session.pendingApprovals.first?.callID)
        .animation(.snappy, value: screen.endedVoiceChat)
    }

    private func approvalSystemImage(for call: ToolCallItem) -> String {
        configuration.capabilities.first { $0.id == call.capabilityID }?.systemImage ?? "wrench.and.screwdriver"
    }

    private var canUseProjects: Bool {
        guard let shellChrome, shellChrome.options.contains(.projects) else { return false }
        return !session.conversation.isIncognito
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: ChatSheet) -> some View {
        switch sheet {
        case .model:
            ModelSelectorSheet(session: session, configuration: configuration)
                .presentationDetents([.medium, .large])
        case .more:
            MoreOptionsSheet(session: session, configuration: configuration)
                .presentationDetents([.medium, .large])
        case .connectors:
            ConnectorsSheet(session: session, configuration: configuration)
                .presentationDetents([.large])
        case .skills:
            SkillsSheet(session: session)
                .presentationDetents([.medium, .large])
        case .projectPicker:
            if let workspace = shellChrome?.workspace {
                ProjectPickerSheet(
                    workspace: workspace,
                    currentProjectID: session.conversation.projectID,
                    onSelect: { projectID in assignProject(projectID, in: workspace) }
                )
                .presentationDetents([.medium, .large])
            }
        case .outline:
            ConversationOutlineSheet(session: session) { itemID in
                screen.scrollTarget = itemID
            }
            .presentationDetents([.medium, .large])
        case .activity:
            ActivitySheet(artifacts: session.activityItems) { artifact in
                pendingArtifact = artifact
            }
            .presentationDetents([.medium, .large])
        case .activitySummary(let rowID):
            ActivitySummarySheet(session: session, rowID: rowID, configuration: configuration)
                .presentationDetents([.medium, .large])
        case .capability(let title, let content):
            OpenChatSheet(title: title, layout: .plain) {
                content
            }
            .presentationDetents([.medium, .large])
        case .shareConversation:
            if let sharing = configuration.sharing {
                ConversationShareSheet(conversation: session.conversation, sharing: sharing)
                    .presentationDetents([.medium])
            }
        case .share(let item):
            ShareSheetContent(item: item)
                .presentationDetents([.medium])
        case .liveVoice:
            if let liveVoice = configuration.registry.liveVoice {
                liveVoice(context, { screen.activeSheet = nil })
                    .presentationDetents([.large])
            }
        }
    }

    private func sheet(for initial: ChatInitialSheet) -> ChatSheet? {
        switch initial {
        case .model: return .model
        case .more: return .more
        case .connectors: return .connectors
        case .skills: return .skills
        case .projectPicker: return .projectPicker
        case .outline: return .outline
        case .activity: return .activity
        case .summary:
            let registry = configuration.registry
            let rows = ThreadLayout.rows(items: session.conversation.items, isGenerating: session.isGenerating, rendersToolResult: { registry.hasToolResultRenderer(for: $0) })
            for case .activity(let id, _) in rows {
                return .activitySummary(rowID: id)
            }
            return nil
        }
    }

    private func presentPendingArtifact() {
        guard let artifact = pendingArtifact else { return }
        pendingArtifact = nil
        screen.fullScreenArtifact = artifact
    }

    @ViewBuilder
    private func fullScreenArtifact(_ artifact: ArtifactItem) -> some View {
        let dismiss: @MainActor () -> Void = { screen.fullScreenArtifact = nil }
        if let view = configuration.registry.fullScreenArtifactView(for: artifact, context: context, dismiss: dismiss) {
            view
        } else {
            OpenChatSheet(title: artifact.title, onClose: dismiss, layout: .plain) {
                ArtifactFallbackCard(artifact: artifact)
            }
        }
    }

    /// Assigns the saved conversation to a project, or restarts an unsaved empty chat inside it.
    private func assignProject(_ projectID: UUID?, in workspace: ChatWorkspace) {
        let conversationID = session.conversation.id
        let previous = session.conversation.projectID.flatMap { id in workspace.projects.first { $0.id == id } }
        if let projectID, let project = workspace.projects.first(where: { $0.id == projectID }) {
            screen.show("Moved to \(project.name)")
        } else if projectID == nil, let previous {
            screen.show("Removed from \(previous.name)")
        }
        if workspace.conversations.contains(where: { $0.id == conversationID }) {
            workspace.send(.assignProject(conversationID: conversationID, projectID: projectID))
        } else {
            let draft = session.draft
            Task {
                await workspace.perform(.newSession(projectID: projectID))
                workspace.activeSession?.draft = draft
            }
        }
    }

    // MARK: Files

    private func importFiles(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            Task {
                let attachments = await AttachmentLoader.load(urls)
                if attachments.count < urls.count {
                    screen.show("Some files couldn't be attached.")
                }
                screen.attach(attachments)
            }
        case .failure(let error):
            OpenChatLog(category: "UI.Files").error("File import failed: \(error)")
            screen.show("Files couldn't be opened. Try again.")
        }
    }
}

/// Reads picked files into attachments off the main actor.
enum AttachmentLoader {
    /// Files larger than this are skipped rather than loaded into memory.
    static let maximumBytes = 25 * 1_024 * 1_024

    static func load(_ urls: [URL]) async -> [ChatAttachment] {
        await Task.detached(priority: .userInitiated) {
            urls.compactMap(loadSync)
        }.value
    }

    static func loadSync(_ url: URL) -> ChatAttachment? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maximumBytes {
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let kind: ChatAttachment.Kind = type.conforms(to: .image) ? .image : (type.conforms(to: .audio) ? .audio : .file)
        return ChatAttachment(
            kind: kind,
            filename: url.lastPathComponent,
            mimeType: type.preferredMIMEType ?? "application/octet-stream",
            data: data
        )
    }
}

/// System share sheet for a capability share request.
struct ShareSheetContent: View {
    let item: CapabilityShareItem

    var body: some View {
        #if os(iOS)
        switch item {
        case .text(let text): ActivityShareSheet(items: [text])
        case .url(let url): ActivityShareSheet(items: [url])
        }
        #else
        OpenChatSheet(title: "Share", layout: .plain) {
            switch item {
            case .text(let text): ShareLink(item: text)
            case .url(let url): ShareLink(item: url)
            }
        }
        #endif
    }
}
