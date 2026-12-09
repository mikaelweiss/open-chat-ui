import Foundation
import SwiftUI
import OpenChatUI
#if os(iOS)
import QuickLook
import UIKit
#endif

/// A generated file: icon, name, format and size, QuickLook preview, and Share.
public struct FileCardView: View {
    public let artifact: ArtifactItem

    private let file: FileDocument

    @State private var fileURL: URL?
    @State private var isPreviewing = false

    @Environment(\.chatTheme) private var theme

    public init(artifact: ArtifactItem) {
        self.artifact = artifact
        self.file = FileDocument(artifact: artifact)
    }

    public var body: some View {
        CapabilityCard(padding: 14) {
            HStack(spacing: 12) {
                Button {
                    if fileURL != nil { isPreviewing = true }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: file.systemImage)
                            .font(.system(size: 18))
                            .foregroundStyle(theme.secondaryTextColor)
                            .frame(width: 44, height: 44)
                            .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(file.filename)
                                .font(theme.bodyFont.weight(.semibold))
                                .foregroundStyle(theme.primaryTextColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(file.data == nil ? "\(file.detailText) · Not available" : file.detailText)
                                .font(theme.captionFont)
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canPreview)
                .accessibilityHint(canPreview ? "Opens a preview" : "")

                if let fileURL {
                    ShareLink(item: fileURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.primaryTextColor)
                            .frame(width: 36, height: 36)
                            .background(theme.cardInsetColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share \(file.filename)")
                }
            }
        }
        .task { prepareFile() }
        #if os(iOS)
        .sheet(isPresented: $isPreviewing) {
            if let fileURL {
                QuickLookSheet(url: fileURL, title: file.filename) { isPreviewing = false }
            }
        }
        #endif
    }

    private var canPreview: Bool {
        #if os(iOS)
        return fileURL != nil
        #else
        return false
        #endif
    }

    private func prepareFile() {
        guard fileURL == nil, let data = file.data else { return }
        fileURL = TemporaryArtifactFile.write(data, filename: file.filename, artifactID: artifact.id)
    }
}

/// Full-screen content for a file opened from the Activity sheet.
struct FileViewerContent: View {
    let artifact: ArtifactItem

    @State private var fileURL: URL?
    @Environment(\.chatTheme) private var theme

    var body: some View {
        let file = FileDocument(artifact: artifact)
        Group {
            #if os(iOS)
            if let fileURL {
                QuickLookPreview(url: fileURL)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                placeholder(file.data == nil ? "This file isn't available." : "Loading preview")
            }
            #else
            placeholder("Previews aren't available on this platform.")
            #endif
        }
        .task {
            guard fileURL == nil, let data = file.data else { return }
            fileURL = TemporaryArtifactFile.write(data, filename: file.filename, artifactID: artifact.id)
        }
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .font(theme.bodyFont)
            .foregroundStyle(theme.secondaryTextColor)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(iOS)
/// QuickLook preview inside a sheet with Done and Share.
struct QuickLookSheet: View {
    let url: URL
    let title: String
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            QuickLookPreview(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done", action: onDone)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url)
                    }
                }
        }
    }
}

/// `QLPreviewController` for a single local file.
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> PreviewDataSource {
        PreviewDataSource(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        controller.reloadData()
    }

    final class PreviewDataSource: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }
    }
}
#endif
