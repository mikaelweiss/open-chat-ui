import Foundation
import SwiftUI
import OpenChatUI

/// Preview card for a generated artifact. Tapping it opens the full-screen viewer.
public struct ArtifactCardView: View {
    public let artifact: ArtifactItem
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme

    public init(artifact: ArtifactItem, context: any CapabilityViewContext) {
        self.artifact = artifact
        self.context = context
    }

    public var body: some View {
        if let document = ArtifactDocument(artifact: artifact) {
            CapabilityCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: document.systemImage)
                            .font(.system(size: 18))
                            .foregroundStyle(theme.secondaryTextColor)
                            .frame(width: 44, height: 44)
                            .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(document.title)
                                .font(theme.bodyFont.weight(.semibold))
                                .foregroundStyle(theme.primaryTextColor)
                                .lineLimit(2)
                            Text(document.typeLabel)
                                .font(theme.captionFont)
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                        Spacer(minLength: 0)
                    }
                    if let snippet = Self.snippet(for: document) {
                        Text(snippet)
                            .font(document.contentType == .code ? theme.codeFont : theme.captionFont)
                            .foregroundStyle(theme.mutedTextColor)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
                    }
                    CapabilityPillButton("Open", systemImage: "arrow.up.left.and.arrow.down.right") {
                        context.openArtifact(artifact)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { context.openArtifact(artifact) }
            .accessibilityElement(children: .contain)
        } else {
            CapabilityUnavailableCard(title: artifact.title)
        }
    }

    /// The first lines of text-based artifacts. Web content is better seen in the viewer.
    static func snippet(for document: ArtifactDocument) -> String? {
        switch document.contentType {
        case .markdown:
            let text = MarkdownPlainText.from(document.content).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        case .code:
            let lines = document.content.split(separator: "\n", omittingEmptySubsequences: true).prefix(3)
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        case .html, .svg:
            return nil
        }
    }
}

/// Full-screen artifact viewer: native bar with Close, Share, and a More menu with Edit details.
public struct ArtifactViewerSheet: View {
    public let artifact: ArtifactItem
    public let context: any CapabilityViewContext
    public let dismiss: @MainActor () -> Void

    @State private var title: String
    @State private var isEditingDetails = false
    @State private var isSharing = false

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(artifact: ArtifactItem, context: any CapabilityViewContext, dismiss: @escaping @MainActor () -> Void) {
        self.artifact = artifact
        self.context = context
        self.dismiss = dismiss
        _title = State(initialValue: artifact.title)
    }

    public var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvasColor.ignoresSafeArea())
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                    #if os(macOS)
                    // A Mac sheet shows one primary action, so the menu takes its own place.
                    ToolbarItem(placement: .primaryAction) { shareButton }
                    ToolbarItem(placement: .automatic) { moreMenu }
                    #else
                    ToolbarItemGroup(placement: .primaryAction) {
                        shareButton
                        moreMenu
                    }
                    #endif
                }
                .navigationDestination(isPresented: $isEditingDetails) {
                    ArtifactDetailsPage(title: title) { newTitle in
                        title = newTitle
                        context.renameArtifact(artifact.id, to: newTitle)
                    }
                }
        }
        .tint(theme.primaryTextColor)
        .sheet(isPresented: $isSharing) {
            ArtifactShareSheet(artifact: artifact, title: title, context: context) {
                isSharing = false
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    isEditingDetails = true
                }
            }
            .environment(\.chatTheme, theme)
            .presentationDetents([.medium, .large])
        }
    }

    private var shareButton: some View {
        Button {
            isSharing = true
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }

    private var moreMenu: some View {
        Menu {
            Button {
                isEditingDetails = true
            } label: {
                Label("Edit details", systemImage: "pencil")
            }
            if let text = copyableText {
                Button {
                    context.copyToClipboard(text)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch artifact.kind {
        case .file:
            FileViewerContent(artifact: artifact)
        case .inlineWidget:
            if let widget = try? artifact.decodePayload(InteractiveWidgetPayload.self) {
                webContent(html: widget.html, allowsFollowUp: widget.allowsFollowUp)
            } else {
                unavailable
            }
        case .artifact:
            if let document = ArtifactDocument(artifact: artifact) {
                switch document.contentType {
                case .html, .svg:
                    if let html = document.webHTML {
                        webContent(html: html, allowsFollowUp: true)
                    }
                case .markdown:
                    ScrollView {
                        MarkdownMessageView(text: document.content)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                    }
                case .code:
                    CodeDocumentView(language: document.language, code: document.content)
                }
            } else {
                unavailable
            }
        }
    }

    @ViewBuilder
    private func webContent(html: String, allowsFollowUp: Bool) -> some View {
        #if os(iOS) || os(macOS)
        SandboxedWebView(
            html: html,
            isScrollEnabled: true,
            onMessage: { message in
                switch message {
                case .resize:
                    break
                case .sendFollowUp(let text):
                    guard allowsFollowUp else { return }
                    dismiss()
                    context.sendFollowUp(text)
                case .copy(let text):
                    context.copyToClipboard(text)
                }
            },
            onOpenExternalURL: { url in openURL(url) }
        )
        .ignoresSafeArea(edges: .bottom)
        #else
        unavailableText("Previews aren't available on this platform.")
        #endif
    }

    private var unavailable: some View {
        unavailableText("This item can't be opened here.")
    }

    private func unavailableText(_ message: String) -> some View {
        Text(message)
            .font(theme.bodyFont)
            .foregroundStyle(theme.secondaryTextColor)
            .multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Sharing

    private var copyableText: String? {
        guard artifact.kind == .artifact else { return nil }
        return ArtifactDocument(artifact: artifact)?.content
    }
}

/// One way to save an artifact: a file in a given format.
struct ArtifactExportFormat: Identifiable, Hashable {
    let title: String
    let subtitle: String
    let systemImage: String
    let filename: String
    let data: Data

    var id: String { filename }

    /// The formats an artifact can be saved as, its own format first.
    static func formats(for artifact: ArtifactItem, title: String) -> [ArtifactExportFormat] {
        let base = ArtifactExport.sanitizedFilename(title.isEmpty ? artifact.title : title)
        switch artifact.kind {
        case .artifact:
            guard let document = ArtifactDocument(artifact: artifact) else { return [] }
            let data = Data(document.content.utf8)
            switch document.contentType {
            case .html:
                return [ArtifactExportFormat(title: "HTML", subtitle: "Standalone web page", systemImage: "chevron.left.forwardslash.chevron.right", filename: base + ".html", data: data)]
            case .svg:
                return [ArtifactExportFormat(title: "SVG", subtitle: "Scalable image", systemImage: "photo", filename: base + ".svg", data: data)]
            case .markdown:
                return [
                    ArtifactExportFormat(title: "Markdown", subtitle: "Plain-text .md file", systemImage: "doc.richtext", filename: base + ".md", data: data),
                    ArtifactExportFormat(title: "Plain text", subtitle: "Text without formatting", systemImage: "doc.plaintext", filename: base + ".txt", data: Data(MarkdownPlainText.from(document.content).utf8))
                ]
            case .code:
                let ext = ArtifactDocument.fileExtension(for: .code, language: document.language)
                return [
                    ArtifactExportFormat(title: "Source file", subtitle: "." + ext + " file", systemImage: "curlybraces", filename: base + "." + ext, data: data),
                    ArtifactExportFormat(title: "Plain text", subtitle: ".txt file", systemImage: "doc.plaintext", filename: base + ".txt", data: data)
                ]
            }
        case .file:
            let file = FileDocument(artifact: artifact)
            guard let data = file.data else { return [] }
            return [ArtifactExportFormat(title: file.filename, subtitle: "Original file", systemImage: "doc", filename: file.filename, data: data)]
        case .inlineWidget:
            guard let widget = try? artifact.decodePayload(InteractiveWidgetPayload.self) else { return [] }
            return [ArtifactExportFormat(title: "HTML", subtitle: "Standalone web page", systemImage: "chevron.left.forwardslash.chevron.right", filename: base + ".html", data: Data(widget.html.utf8))]
        }
    }
}

/// Share sheet for an artifact: a Share tab with a link that always shows the latest version, when the
/// app has a sharing service, and an Export tab with the file formats it can be saved as.
struct ArtifactShareSheet: View {
    let artifact: ArtifactItem
    let title: String
    let context: any CapabilityViewContext
    let onEditDetails: () -> Void

    private enum Tab: String, CaseIterable, Identifiable {
        case share = "Share"
        case export = "Export"
        var id: String { rawValue }
    }

    @Environment(\.chatTheme) private var theme
    @State private var tab: Tab = .share
    @State private var isCreatingLink = false
    @State private var linkError: String?
    @State private var sharedLink: SharedLink?
    @State private var hasSharing = true

    private struct SharedLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var formats: [ArtifactExportFormat] {
        ArtifactExportFormat.formats(for: artifact, title: title)
    }

    var body: some View {
        OpenChatSheet(title: title) {
            Section {
                Picker("Share or export", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            switch tab {
            case .share: shareTab
            case .export: exportTab
            }
        } trailing: {
            Button(action: onEditDetails) {
                Label("Edit details", systemImage: "pencil")
            }
        }
        #if os(iOS)
        .sheet(item: $sharedLink) { link in
            ActivityShareSheet(items: [link.url])
                .presentationDetents([.medium, .large])
        }
        #endif
    }

    @ViewBuilder
    private var shareTab: some View {
        if hasSharing {
            OpenChatSheetSection("Sending this to someone?", footer: linkError ?? "Unlike a file, a link shows the latest version.") {
                Button {
                    makeLink(copy: true)
                } label: {
                    OpenChatSheetRow(systemImage: "link", title: isCreatingLink ? "Creating link..." : "Copy link")
                }
                .buttonStyle(.plain)
                .disabled(isCreatingLink)
                Button {
                    makeLink(copy: false)
                } label: {
                    OpenChatSheetRow(systemImage: "square.and.arrow.up", title: "Share link")
                }
                .buttonStyle(.plain)
                .disabled(isCreatingLink)
            }
        } else if let first = formats.first, let url = TemporaryArtifactFile.write(first.data, filename: first.filename, artifactID: artifact.id) {
            OpenChatSheetSection(footer: "Sends a copy of the file. Later changes aren't included.") {
                ShareLink(item: url) {
                    OpenChatSheetRow(systemImage: "square.and.arrow.up", title: "Share file", subtitle: first.filename)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var exportTab: some View {
        if formats.isEmpty {
            OpenChatSheetSection {
                OpenChatSheetRow(title: "This artifact can't be saved as a file.")
            }
        } else {
            OpenChatSheetSection {
                ForEach(formats) { format in
                    if let url = TemporaryArtifactFile.write(format.data, filename: format.filename, artifactID: artifact.id) {
                        ShareLink(item: url) {
                            OpenChatSheetRow(systemImage: format.systemImage, title: format.title, subtitle: format.subtitle) {
                                Image(systemName: "arrow.down.to.line")
                                    .foregroundStyle(theme.mutedTextColor)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func makeLink(copy: Bool) {
        isCreatingLink = true
        linkError = nil
        Task {
            defer { isCreatingLink = false }
            do {
                guard let url = try await context.artifactShareLink(for: artifact) else {
                    hasSharing = false
                    return
                }
                if copy {
                    context.copyToClipboard(url.absoluteString)
                } else {
                    #if os(iOS)
                    sharedLink = SharedLink(url: url)
                    #else
                    context.copyToClipboard(url.absoluteString)
                    #endif
                }
            } catch {
                linkError = "The link couldn't be created. Try again."
            }
        }
    }
}

/// "Edit details": the artifact's title, saved from the bar.
struct ArtifactDetailsPage: View {
    let title: String
    let onSave: (String) -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var hasLoaded = false

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        OpenChatSheet(title: "Edit details", isPushed: true) {
            OpenChatSheetSection("Title") {
                TextField("Title", text: $draft, prompt: Text("Title"))
                    .labelsHidden()
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .padding(.vertical, 4)
            }
        } trailing: {
            Button(role: .confirm) {
                onSave(trimmed)
                dismiss()
            }
            .disabled(trimmed.isEmpty)
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            draft = title
        }
    }
}
