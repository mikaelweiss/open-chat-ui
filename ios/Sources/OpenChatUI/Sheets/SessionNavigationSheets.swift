import Foundation
import SwiftUI

/// Floating find bar that replaces the composer: query, "N of M", previous/next, and Done.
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
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(theme.mutedTextColor)
                    TextField("Find in session", text: $screen.findQuery)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .submitLabel(.search)
                        .onSubmit { step(forward: true) }
                    if hasQuery {
                        Text(screen.find.label)
                            .font(theme.captionFont)
                            .foregroundStyle(theme.secondaryTextColor)
                            .monospacedDigit()
                            .fixedSize()
                    }
                    Button {
                        step(forward: false)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .accessibilityLabel("Previous match")
                    Button {
                        step(forward: true)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel("Next match")
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.primaryTextColor)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .glassEffect(.regular, in: .capsule)

                Button {
                    isFocused = false
                    screen.isFindActive = false
                } label: {
                    Text("Done")
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(theme.primaryTextColor)
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                }
                .buttonStyle(.plain)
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

/// "Conversation outline": searchable list of turns and headings; tapping one jumps to it.
struct ConversationOutlineSheet: View {
    let session: ChatSession
    let onJump: (String) -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var entries: [OutlineEntry] {
        let all = session.outline
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        OpenChatSheet(title: "Conversation outline", search: $query, searchPrompt: "Words from a message") {
            if entries.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: session.outline.isEmpty ? "Nothing to show yet." : "No turns match your search.")
                }
            } else {
                OpenChatSheetSection {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { OpenChatSheetDivider() }
                        Button {
                            onJump(entry.itemID)
                            dismiss()
                        } label: {
                            row(for: entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(for entry: OutlineEntry) -> some View {
        let isTurn = entry.kind == .turn
        let indent: CGFloat
        if case .heading(let level) = entry.kind {
            indent = CGFloat(max(level - 1, 0)) * 12
        } else {
            indent = 0
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(isTurn ? "You" : brand.assistantName)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(isTurn ? theme.secondaryTextColor : theme.accentColor)
            Text(entry.title)
                .font(theme.bodyFont)
                .foregroundStyle(theme.primaryTextColor)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.leading, 16 + indent)
        .padding(.trailing, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            ForEach(Array(items.enumerated()), id: \.element.id) { index, artifact in
                if index > 0 { OpenChatSheetDivider() }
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
enum ArtifactExport {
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

    static func sanitizedFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trimmed.isEmpty ? "File" : String(trimmed.prefix(120))
    }
}
