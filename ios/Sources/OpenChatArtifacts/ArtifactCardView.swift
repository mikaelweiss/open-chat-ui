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

/// Full-screen artifact viewer with floating glass Close, Share, and a More menu with Edit details.
public struct ArtifactViewerSheet: View {
    public let artifact: ArtifactItem
    public let context: any CapabilityViewContext
    public let dismiss: @MainActor () -> Void

    @State private var title: String
    @State private var isEditingDetails = false
    @State private var draftTitle = ""
    @State private var shareURL: URL?

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(artifact: ArtifactItem, context: any CapabilityViewContext, dismiss: @escaping @MainActor () -> Void) {
        self.artifact = artifact
        self.context = context
        self.dismiss = dismiss
        _title = State(initialValue: artifact.title)
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvasColor.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
            .task { prepareShareFile() }
            .alert("Edit details", isPresented: $isEditingDetails) {
                TextField("Title", text: $draftTitle)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { title = trimmed }
                }
            } message: {
                Text("Change the title shown for this artifact.")
            }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            GlassEffectContainer {
                GlassCircleButton(systemImage: "xmark", size: 44, accessibilityLabel: "Close") {
                    dismiss()
                }
            }
            Text(title)
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    shareButton
                    Menu {
                        Button {
                            draftTitle = title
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
                        glassIcon("ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var shareButton: some View {
        if let shareURL {
            ShareLink(item: shareURL) { glassIcon("square.and.arrow.up") }
                .accessibilityLabel("Share")
        } else if let text = copyableText {
            ShareLink(item: text) { glassIcon("square.and.arrow.up") }
                .accessibilityLabel("Share")
        }
    }

    private func glassIcon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(theme.primaryTextColor)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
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

    private func prepareShareFile() {
        guard shareURL == nil else { return }
        switch artifact.kind {
        case .artifact:
            guard let document = ArtifactDocument(artifact: artifact) else { return }
            let filename = "\(title).\(ArtifactDocument.fileExtension(for: document.contentType))"
            shareURL = TemporaryArtifactFile.write(Data(document.content.utf8), filename: filename, artifactID: artifact.id)
        case .file:
            let file = FileDocument(artifact: artifact)
            guard let data = file.data else { return }
            shareURL = TemporaryArtifactFile.write(data, filename: file.filename, artifactID: artifact.id)
        case .inlineWidget:
            return
        }
    }
}
