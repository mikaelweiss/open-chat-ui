import Foundation
import SwiftUI

/// Find bar that replaces the composer: a glass close button, the search field with its match count,
/// and a previous and next capsule.
struct FindInSessionBar: View {
    @Bindable var screen: ChatScreenState

    @Environment(\.chatTheme) private var theme
    @FocusState private var isFocused: Bool

    private var hasQuery: Bool {
        !screen.findQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                GlassCircleButton(systemImage: "xmark", size: 48, accessibilityLabel: "Close find") {
                    isFocused = false
                    screen.isFindActive = false
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(theme.secondaryTextColor)
                    TextField("Find in session", text: $screen.findQuery)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .submitLabel(.search)
                        .onSubmit { step(forward: true) }
                    if hasQuery {
                        Text("\(screen.find.total)")
                            .font(theme.captionFont)
                            .foregroundStyle(theme.secondaryTextColor)
                            .monospacedDigit()
                            .fixedSize()
                            .accessibilityLabel(screen.find.label)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
                .glassEffect(.regular, in: .capsule)

                HStack(spacing: 0) {
                    Button {
                        step(forward: false)
                    } label: {
                        Image(systemName: "chevron.up")
                            .frame(width: 40, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Previous match")
                    Button {
                        step(forward: true)
                    } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 40, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Next match")
                }
                .buttonStyle(.plain)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(screen.find.total > 0 ? theme.primaryTextColor : theme.mutedTextColor)
                .disabled(screen.find.total == 0)
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .onAppear { isFocused = true }
    }

    private func step(forward: Bool) {
        guard screen.find.total > 0 else { return }
        if forward { screen.find.next() } else { screen.find.previous() }
        screen.scrollTarget = screen.find.currentItemID
    }
}

/// "Conversation outline": every message with who sent it and when; tapping one jumps to it.
struct ConversationOutlineSheet: View {
    let session: ChatSession
    let onJump: (String) -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    /// Every visible message in order, as one plain-text line each.
    private var messages: [MessageItem] {
        let all = session.conversation.messages.filter { ($0.role == .user || $0.role == .assistant) && !$0.text.isEmpty }
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return all }
        return all.filter { $0.text.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        OpenChatSheet(title: "Conversation outline", search: $query, searchPrompt: "Words from a message") {
            let messages = self.messages
            if messages.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: session.conversation.messages.isEmpty ? "Nothing to show yet." : "No messages match your search.")
                }
            } else {
                OpenChatSheetSection {
                    ForEach(messages) { message in
                        Button {
                            onJump(message.id)
                            dismiss()
                        } label: {
                            row(for: message)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(for message: MessageItem) -> some View {
        let isUser = message.role == .user
        return HStack(alignment: .top, spacing: 12) {
            Group {
                if isUser {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .foregroundStyle(theme.secondaryTextColor)
                } else if brand.mark != .none {
                    OpenChatBrandMark(size: 16)
                        .frame(width: 28, height: 28)
                        .background(theme.elevatedSurfaceColor, in: Circle())
                } else {
                    Image(systemName: "sparkle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.accentColor)
                        .frame(width: 28, height: 28)
                        .background(theme.elevatedSurfaceColor, in: Circle())
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(isUser ? "You" : brand.assistantName)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryTextColor)
                Text(MarkdownPlainText.from(message.text).replacingOccurrences(of: "\n", with: " "))
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(message.createdAt.formatted(.dateTime.hour().minute().month(.abbreviated).day()))
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// "Activity": every artifact and file in the chat, with a Download action for files.
struct ActivitySheet: View {
    let artifacts: [ArtifactItem]
    let onOpen: (ArtifactItem) -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var exportURLs: [URL] = []

    private var files: [ArtifactItem] { artifacts.filter { $0.kind == .file } }
    private var others: [ArtifactItem] { artifacts.filter { $0.kind != .file } }

    var body: some View {
        OpenChatSheet(title: "Activity") {
            if artifacts.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: "No artifacts or files in this chat yet.")
                }
            }
            if !others.isEmpty {
                section("Artifacts", items: others)
            }
            if !files.isEmpty {
                section("Files", items: files)
            }
            if !exportURLs.isEmpty {
                ShareLink(items: exportURLs) {
                    Text(exportURLs.count == 1 ? "Download 1 file" : "Download \(exportURLs.count) files")
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(theme.primaryActionForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(theme.primaryActionFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .task(id: files.map(\.id)) {
            let pending = self.files
            exportURLs = await Task.detached(priority: .utility) {
                ArtifactExport.temporaryFiles(for: pending)
            }.value
        }
    }

    private func section(_ title: String, items: [ArtifactItem]) -> some View {
        OpenChatSheetSection(title) {
            ForEach(items, id: \.id) { artifact in
                Button {
                    onOpen(artifact)
                    dismiss()
                } label: {
                    OpenChatSheetRow(systemImage: ArtifactExport.systemImage(for: artifact), title: artifact.title, subtitle: ArtifactExport.subtitle(for: artifact)) {
                        DisclosureChevron()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Writes file artifacts to temporary files so they can be shared or saved.
public enum ArtifactExport {
    static func systemImage(for artifact: ArtifactItem) -> String {
        switch artifact.kind {
        case .inlineWidget: return "square.grid.2x2"
        case .artifact: return "doc.richtext"
        case .file: return "doc"
        }
    }

    static func subtitle(for artifact: ArtifactItem) -> String {
        switch artifact.kind {
        case .inlineWidget: return "Interactive card"
        case .artifact: return "Artifact"
        case .file: return artifact.filename ?? "File"
        }
    }

    /// Local file URLs for each file artifact. Remote URLs are skipped; they aren't downloaded here.
    static func temporaryFiles(for artifacts: [ArtifactItem]) -> [URL] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenChatExports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        var urls: [URL] = []
        var usedNames: Set<String> = []
        for artifact in artifacts where artifact.kind == .file {
            let data: Data
            switch artifact.storage {
            case .url(let url):
                if url.isFileURL { urls.append(url) }
                continue
            case .data(let bytes):
                data = bytes
            case .inline(let text):
                data = Data(text.utf8)
            }
            var name = sanitizedFilename(artifact.filename ?? artifact.title)
            if usedNames.contains(name) { name = "\(UUID().uuidString.prefix(4))-\(name)" }
            usedNames.insert(name)
            let url = directory.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                urls.append(url)
            } catch {
                OpenChatLog(category: "UI.Activity").error("Writing export failed: \(error)")
            }
        }
        return urls
    }

    /// A filename-safe version of a title, or "File" when nothing usable is left.
    public static func sanitizedFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trimmed.isEmpty ? "File" : String(trimmed.prefix(120))
    }
}
