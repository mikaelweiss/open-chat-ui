import Foundation
import SwiftUI

/// The workspace sidebar: Pinned (projects and chats) and Recents. On phones it slides in with the brand
/// title and a docked bottom bar. As a column on iPad and Mac, it also switches pages and uses the
/// system's sidebar search.
struct WorkspaceSidebar: View {
    let workspace: ChatWorkspace
    let configuration: OpenChatConfiguration
    let options: WorkspaceShellOptions
    /// The page shown beside the sidebar, when the sidebar is a column.
    var columnTab: Binding<WorkspaceTab>?
    let onClose: () -> Void
    let onOpenChat: () -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @State private var searchText = ""
    @State private var isPinnedExpanded = true
    @State private var expandedProjects: Set<UUID> = []
    @State private var renaming: ChatConversation?
    @State private var renameText = ""
    @State private var projectPickerTarget: ChatConversation?
    @State private var deleting: ChatConversation?

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var pinnedChats: [ChatConversation] {
        workspace.pinnedConversations
    }

    private var pinnedProjects: [ChatProject] {
        options.contains(.projects) ? workspace.pinnedProjects : []
    }

    var body: some View {
        Group {
            if columnTab != nil {
                list
                    .safeAreaBar(edge: .bottom, spacing: 0) { columnSettings }
                    .searchable(text: $searchText, placement: .sidebar, prompt: "Search")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    .background(theme.surfaceColor.ignoresSafeArea())
                    #endif
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(brand.appName)
                        .font(theme.brandTitleFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                    list
                    bottomBar
                }
                .frame(maxHeight: .infinity)
                .background(theme.canvasColor.ignoresSafeArea())
            }
        }
        .onChange(of: searchText) { _, query in
            workspace.send(.searchSessions(query))
        }
        .confirmationDialog(
            "Delete this chat?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let deleting { workspace.send(.deleteSession(deleting.id)) }
                deleting = nil
            }
        } message: {
            Text("This can't be undone.")
        }
        .sheet(item: $projectPickerTarget) { conversation in
            ProjectPickerSheet(workspace: workspace, currentProjectID: conversation.projectID) { projectID in
                workspace.send(.assignProject(conversationID: conversation.id, projectID: projectID))
            }
            .openChatEnvironment(configuration)
            .presentationDetents([.medium, .large])
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if isSearching {
                    searchResults
                } else {
                    if let columnTab {
                        columnPages(columnTab)
                    }
                    if !pinnedChats.isEmpty || !pinnedProjects.isEmpty {
                        pinnedSection
                    }
                    recentsSection
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Column

    private func columnPages(_ tab: Binding<WorkspaceTab>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            columnRow("New chat", systemImage: "square.and.pencil", isSelected: false) {
                workspace.send(.newSession())
                onOpenChat()
            }
            ForEach(WorkspaceTab.allCases.filter { $0 != .chats && (options.contains(.projects) || $0 != .projects) }) { page in
                columnRow(page.title, systemImage: page.systemImage, isSelected: tab.wrappedValue == page) {
                    tab.wrappedValue = page
                }
            }
        }
        .padding(.bottom, 12)
    }

    private func columnRow(_ title: String, systemImage: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 22)
                Text(title)
                    .font(rowFont)
                    .foregroundStyle(theme.primaryTextColor)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Self.rowVerticalPadding)
            .background(isSelected ? theme.primaryTextColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var columnSettings: some View {
        if let openSettings = configuration.onOpenSettings {
            columnRow("Settings", systemImage: "gearshape", isSelected: false) { openSettings() }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
    }

    // MARK: Sections

    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader("Pinned", isExpanded: isPinnedExpanded) {
                withAnimation(Self.disclosureAnimation) { isPinnedExpanded.toggle() }
            }
            if isPinnedExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(pinnedProjects) { project in
                        projectRow(project)
                        if expandedProjects.contains(project.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                newChatRow(inProject: project.id)
                                ForEach(workspace.conversations(inProject: project.id)) { conversation in
                                    conversationRow(conversation, systemImage: "bubble.left")
                                }
                            }
                            .padding(.leading, 20)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    ForEach(pinnedChats) { conversation in
                        conversationRow(conversation, systemImage: "bubble.left")
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .clipped()
        .padding(.bottom, 12)
    }

    /// Slides disclosed rows in and out from under their header.
    private static let disclosureAnimation = Animation.spring(response: 0.38, dampingFraction: 0.86)

    private func newChatRow(inProject projectID: UUID) -> some View {
        Button {
            workspace.send(.newSession(projectID: projectID))
            onOpenChat()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 22)
                Text("New chat")
                    .font(rowFont)
                    .foregroundStyle(theme.primaryTextColor)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Self.rowVerticalPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Touch rows are about 48pt tall, like the system's comfortable list rows. Mac rows are denser.
    #if os(macOS)
    private static let rowVerticalPadding: CGFloat = 6
    private var rowFont: Font { theme.bodyFont(size: 13) }
    private var headerFont: Font { theme.bodyFont(size: 11, weight: .semibold) }
    #else
    private static let rowVerticalPadding: CGFloat = 13
    private var rowFont: Font { theme.bodyFont }
    private var headerFont: Font { theme.bodyFont(size: 15, weight: .semibold) }
    #endif

    private var recentsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !workspace.recentConversations.isEmpty {
                sectionHeader("Recents", isExpanded: nil, action: nil)
                ForEach(workspace.recentConversations) { conversation in
                    conversationRow(conversation)
                }
            } else if workspace.conversations.isEmpty {
                sectionHeader("Recents", isExpanded: nil, action: nil)
                Text("Your chats show up here.")
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        sectionHeader("Results", isExpanded: nil, action: nil)
        if workspace.searchResults.isEmpty {
            Text("No chats match your search.")
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        } else {
            ForEach(workspace.searchResults) { conversation in
                searchResultRow(conversation)
            }
        }
    }

    /// Title with the matching text under it.
    private func searchResultRow(_ conversation: ChatConversation) -> some View {
        Button {
            workspace.send(.selectSession(conversation.id))
            onOpenChat()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title)
                    .font(rowFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(1)
                if let snippet = ChatWorkspace.searchSnippet(for: searchText, in: conversation) {
                    Text(highlighted(snippet))
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func highlighted(_ snippet: String) -> AttributedString {
        var text = AttributedString(snippet)
        MarkdownInlineRenderer.highlight(searchText, in: &text, color: theme.highlightColor)
        return text
    }

    private func sectionHeader(_ title: String, isExpanded: Bool?, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(headerFont)
                Spacer()
                if let isExpanded {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
            }
            .foregroundStyle(theme.secondaryTextColor)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(action != nil)
        .accessibilityAddTraits(.isHeader)
    }

    private func projectRow(_ project: ChatProject) -> some View {
        let isExpanded = expandedProjects.contains(project.id)
        return Button {
            withAnimation(Self.disclosureAnimation) {
                if isExpanded { expandedProjects.remove(project.id) } else { expandedProjects.insert(project.id) }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 22)
                Text(project.name)
                    .font(rowFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.mutedTextColor)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Self.rowVerticalPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(project.name), project")
        .accessibilityHint(isExpanded ? "Hides its chats" : "Shows its chats")
    }

    private func conversationRow(_ conversation: ChatConversation, systemImage: String? = nil) -> some View {
        let isSelected = workspace.selectedConversationID == conversation.id && !workspace.isIncognito && (columnTab?.wrappedValue ?? .chats) == .chats
        let selectionColor = columnTab == nil ? theme.elevatedSurfaceColor : theme.primaryTextColor.opacity(0.08)
        return Button {
            workspace.send(.selectSession(conversation.id))
            onOpenChat()
        } label: {
            HStack(spacing: systemImage == nil ? 8 : 10) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(theme.secondaryTextColor)
                        .frame(width: 22)
                        .overlay(alignment: .topTrailing) {
                            if conversation.isUnread {
                                Circle().fill(theme.accentColor).frame(width: 7, height: 7).offset(x: 2, y: -2)
                            }
                        }
                } else {
                    Circle()
                        .fill(theme.accentColor)
                        .frame(width: 7, height: 7)
                        .opacity(conversation.isUnread ? 1 : 0)
                        .accessibilityHidden(true)
                }
                Text(conversation.title)
                    .font(rowFont.weight(conversation.isUnread ? .semibold : .regular))
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Self.rowVerticalPadding)
            .background(isSelected ? selectionColor : Color.clear, in: RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(conversation.isUnread ? "\(conversation.title), unread" : conversation.title)
        .popover(isPresented: Binding(
            get: { renaming?.id == conversation.id },
            set: { if !$0 { renaming = nil } }
        ), arrowEdge: .bottom) {
            RenamePopover(text: $renameText, onCancel: { renaming = nil }) { name in
                workspace.send(.renameSession(conversation.id, name))
                renaming = nil
            }
        }
        .contextMenu {
            Button {
                workspace.send(.togglePin(conversation.id))
            } label: {
                Label(conversation.isPinned ? "Unpin" : "Pin", systemImage: conversation.isPinned ? "pin.slash" : "pin")
            }
            Button {
                workspace.send(.markUnread(conversation.id, !conversation.isUnread))
            } label: {
                Label(conversation.isUnread ? "Mark as read" : "Mark as unread", systemImage: conversation.isUnread ? "envelope.open" : "envelope.badge")
            }
            Button {
                renameText = conversation.title
                renaming = conversation
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            if options.contains(.projects) {
                Button {
                    projectPickerTarget = conversation
                } label: {
                    Label(conversation.projectID == nil ? "Add to project" : "Change project", systemImage: "folder")
                }
            }
            Divider()
            Button(role: .destructive) {
                deleting = conversation
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if let openSettings = configuration.onOpenSettings {
                    GlassCircleButton(size: Self.barHeight, accessibilityLabel: "Settings", action: { openSettings() }) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(theme.primaryTextColor)
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.secondaryTextColor)
                    TextField("Search", text: $searchText)
                        .font(rowFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .autocorrectionDisabled()
                    if isSearching {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(theme.mutedTextColor)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: Self.barHeight)
                .glassEffect(.regular.interactive(), in: .capsule)

                PrimaryCircleButton(systemImage: "square.and.pencil", size: Self.barHeight, glyphOffset: newChatGlyphOffset, accessibilityLabel: "New chat") {
                    workspace.send(.newSession())
                    onOpenChat()
                }
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 24)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private static let barHeight: CGFloat = 48
}
