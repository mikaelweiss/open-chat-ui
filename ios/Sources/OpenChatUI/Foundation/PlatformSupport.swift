import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Clipboard access behind one call so views never touch UIKit directly.
@MainActor
public enum OpenChatPasteboard {
    private static let log = OpenChatLog(category: "UI.Pasteboard")

    public static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #else
        log.info("Clipboard copy isn't supported on this platform")
        #endif
    }

    public static func copyImage(_ data: Data) {
        #if os(iOS)
        if let image = UIImage(data: data) {
            UIPasteboard.general.image = image
        }
        #elseif os(macOS)
        if let image = NSImage(data: data) {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([image])
        }
        #else
        log.info("Clipboard image copy isn't supported on this platform")
        #endif
    }
}

/// Shows image bytes, or a neutral photo glyph when they can't be decoded on this platform.
struct AttachmentImage: View {
    let data: Data?
    var contentMode: ContentMode = .fill

    @Environment(\.chatTheme) private var theme

    var body: some View {
        #if os(iOS)
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            placeholder
        }
        #elseif os(macOS)
        if let data, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            placeholder
        }
        #else
        placeholder
        #endif
    }

    private var placeholder: some View {
        ZStack {
            theme.elevatedSurfaceColor
            Image(systemName: "photo")
                .foregroundStyle(theme.mutedTextColor)
        }
    }
}

#if os(iOS)
/// System share sheet, used for share requests from capability views.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

extension View {
    /// Hides the navigation bar where one exists; OpenChatUI sheets draw their own header.
    @ViewBuilder
    func openChatHidesNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// Full-screen cover on iOS, a sheet elsewhere.
    @ViewBuilder
    func openChatFullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        sheet(item: item, content: content)
        #endif
    }

    @ViewBuilder
    func openChatFullScreenCover<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }

    /// Keyboard and capitalization hints for single-line text inputs.
    @ViewBuilder
    func openChatURLInput() -> some View {
        #if os(iOS)
        keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        self
        #endif
    }
}
