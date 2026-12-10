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

/// Floating glass chrome at the top of the chat.
struct ChatTopBar: View {
    let session: ChatSession
    let screen: ChatScreenState
    let shell: ChatShellChrome?

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    private var isEmpty: Bool { session.conversation.isEmpty }
    private var isIncognito: Bool { session.conversation.isIncognito }
    private var hasActivity: Bool { !session.activityItems.isEmpty }

    private var savedConversation: ChatConversation? {
        shell?.workspace.conversations.first { $0.id == session.conversation.id }
    }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if let shell, shell.options.contains(.sidebar) {
                    GlassCircleButton(accessibilityLabel: "Open sidebar", action: { shell.openSidebar() }) {
                        MenuBarsGlyph()
                    }
                }
                Spacer(minLength: 0)
                trailing
            }
        }
        .overlay {
            if isIncognito {
                Text("Incognito")
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(alignment: .top) { scrollFade }
    }

    /// Fades the thread out under the floating controls so text and cards don't clash with the glass.
    private var scrollFade: some View {
        LinearGradient(
            stops: [
                .init(color: theme.canvasColor, location: 0),
                .init(color: theme.canvasColor, location: 0.5),
                .init(color: theme.canvasColor.opacity(0.75), location: 0.72),
                .init(color: .clear, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .padding(.bottom, -14)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var trailing: some View {
        if isIncognito, let shell {
            GlassCircleButton(systemImage: "xmark", accessibilityLabel: "Leave Incognito") {
                shell.workspace.send(.exitIncognito)
            }
        } else if isEmpty {
            if let shell, shell.options.contains(.incognito) {
                GlassCircleButton(accessibilityLabel: "Start an Incognito chat", action: { shell.workspace.send(.enterIncognito) }) {
                    GhostGlyph()
                }
            }
        } else {
            HStack(spacing: 0) {
                if hasActivity {
                    capsuleButton("rectangle.stack", label: "Activity") {
                        screen.activeSheet = .activity
                    }
                } else if let shell {
                    capsuleButton("square.and.pencil", label: "New chat") {
                        shell.workspace.send(.newSession())
                    }
                }
                sessionMenu
            }
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private func capsuleButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(theme.primaryTextColor)
                .offset(systemImage == "square.and.pencil" ? newChatGlyphOffset : .zero)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
            ShareLink(item: SessionTranscript.text(for: session.conversation, assistantName: brand.assistantName)) {
                Label("Share", systemImage: "square.and.arrow.up")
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
                }
                Divider()
                Button(role: .destructive) {
                    screen.isConfirmingDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(theme.primaryTextColor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More options")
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
