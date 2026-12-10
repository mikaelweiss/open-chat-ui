import Foundation
import SwiftUI

/// What a `ChatWorkspaceView` adds around an embedded `ChatView`.
public struct ChatShellChrome {
    public var workspace: ChatWorkspace
    public var options: WorkspaceShellOptions
    public var openSidebar: @MainActor () -> Void
    /// Shown under the idle composer, for example the bottom tab bar. It steps aside while typing.
    public var bottomBar: AnyView?
    /// An artifact in this chat to open full screen, picked elsewhere in the shell.
    public var pendingArtifactID: String?
    public var clearPendingArtifact: @MainActor () -> Void

    public init(
        workspace: ChatWorkspace,
        options: WorkspaceShellOptions,
        openSidebar: @escaping @MainActor () -> Void,
        bottomBar: AnyView? = nil,
        pendingArtifactID: String? = nil,
        clearPendingArtifact: @escaping @MainActor () -> Void = {}
    ) {
        self.workspace = workspace
        self.options = options
        self.openSidebar = openSidebar
        self.bottomBar = bottomBar
        self.pendingArtifactID = pendingArtifactID
        self.clearPendingArtifact = clearPendingArtifact
    }
}

/// The chat's buttons in the native navigation bar: sidebar on the leading side, and Incognito, New
/// chat or Activity, and the session menu on the trailing side. The system groups and places them
/// exactly as it does on every other screen.
struct ChatToolbar: ToolbarContent {
    let session: ChatSession
    let screen: ChatScreenState
    let shell: ChatShellChrome?
    let theme: ChatTheme
    let brand: OpenChatBrandConfig
    /// The app publishes share links, so Share opens the link sheet instead of the system sheet.
    let canShareLinks: Bool

    private var isEmpty: Bool { session.conversation.isEmpty }
    private var isIncognito: Bool { session.conversation.isIncognito }
    private var hasActivity: Bool { !session.activityItems.isEmpty }

    private var savedConversation: ChatConversation? {
        shell?.workspace.conversations.first { $0.id == session.conversation.id }
    }

    private var project: ChatProject? {
        guard let projectID = session.conversation.projectID else { return nil }
        return shell?.workspace.projects.first { $0.id == projectID }
    }

    var body: some ToolbarContent {
        if let shell, shell.options.contains(.sidebar) {
            ToolbarItem(placement: .navigation) {
                Button { shell.openSidebar() } label: {
                    MenuBarsGlyph()
                }
                .accessibilityLabel("Open sidebar")
            }
        }
        if let project, !isIncognito {
            ToolbarSpacer(.fixed, placement: .navigation)
            ToolbarItem(placement: .navigation) {
                Button { screen.activeSheet = .projectPicker } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 13, weight: .medium))
                        Text(project.name)
                            .font(theme.bodyFont(size: 14, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.primaryTextColor)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: 170)
                }
                .accessibilityLabel("Project: \(project.name)")
                .accessibilityHint("Changes or removes the project")
            }
        }
        if isIncognito {
            ToolbarItem(placement: .principal) {
                Text("Incognito")
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
            }
        }
        if isIncognito, let shell {
            ToolbarItem(placement: .primaryAction) {
                Button { shell.workspace.send(.exitIncognito) } label: {
                    Label("Leave Incognito", systemImage: "xmark")
                }
            }
        } else if isEmpty {
            if let shell, shell.options.contains(.incognito) {
                ToolbarItem(placement: .primaryAction) {
                    Button { shell.workspace.send(.enterIncognito) } label: {
                        GhostGlyph()
                    }
                    .accessibilityLabel("Start an Incognito chat")
                }
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                if hasActivity {
                    Button { screen.activeSheet = .activity } label: {
                        Label("Activity", systemImage: "rectangle.stack")
                    }
                } else if let shell {
                    Button { shell.workspace.send(.newSession()) } label: {
                        Image(systemName: "square.and.pencil")
                            .offset(newChatGlyphOffset)
                    }
                    .accessibilityLabel("New chat")
                }
                sessionMenu
            }
        }
    }

    private var sessionMenu: some View {
        Menu {
            if let shell {
                Button {
                    shell.workspace.send(.newSession())
                } label: {
                    Label("New session", systemImage: "square.and.pencil")
                }
                if let saved = savedConversation {
                    Button {
                        shell.workspace.send(.togglePin(saved.id))
                    } label: {
                        Label(saved.isPinned ? "Unpin" : "Pin", systemImage: saved.isPinned ? "pin.slash" : "pin")
                    }
                }
            }
            Button {
                screen.isFindActive = true
            } label: {
                Label("Find in session", systemImage: "magnifyingglass")
            }
            Button {
                screen.activeSheet = .outline
            } label: {
                Label("Conversation outline", systemImage: "list.bullet.indent")
            }
            if canShareLinks, !isIncognito {
                Button {
                    screen.activeSheet = .shareConversation
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else {
                ShareLink(item: SessionTranscript.text(for: session.conversation, assistantName: brand.assistantName)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            if let shell, let saved = savedConversation {
                Button {
                    screen.renameText = saved.title
                    screen.isRenaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                if shell.options.contains(.projects) {
                    Button {
                        screen.activeSheet = .projectPicker
                    } label: {
                        Label(saved.projectID == nil ? "Add to project" : "Change project", systemImage: "folder")
                    }
                    if saved.projectID != nil {
                        Button {
                            screen.removeFromProjectRequested = true
                        } label: {
                            Label("Remove from project", systemImage: "folder.badge.minus")
                        }
                    }
                }
                Divider()
                Button(role: .destructive) {
                    screen.isConfirmingDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } label: {
            Label("More options", systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
    }
}

/// Plain-text transcript for sharing a conversation.
public enum SessionTranscript {
    public static func text(for conversation: ChatConversation, assistantName: String) -> String {
        var lines: [String] = [conversation.title]
        for message in conversation.messages {
            switch message.role {
            case .user:
                lines.append("You:\n" + message.text)
            case .assistant:
                lines.append("\(assistantName):\n" + MarkdownPlainText.from(message.text))
            case .system, .developer:
                continue
            }
        }
        return lines.joined(separator: "\n\n")
    }
}
