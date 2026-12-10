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
public struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

/// The widest the thread and composer grow, so lines stay readable on iPad and Mac.
let openChatReadableWidth: CGFloat = 760

extension View {
    /// Centers content in a column no wider than `openChatReadableWidth`.
    func openChatReadableColumn() -> some View {
        frame(maxWidth: openChatReadableWidth)
            .frame(maxWidth: .infinity)
    }

    /// Inline navigation title on iOS; other platforms have one style.
    @ViewBuilder
    func openChatInlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Native toolbar search: a Search button in the bar that opens the field above the keyboard,
    /// so the list never carries a search field of its own. Pair with `OpenChatSearchToolbarItem`.
    @ViewBuilder
    func openChatSearch(text: Binding<String>, isPresented: Binding<Bool>, prompt: String) -> some View {
        #if os(iOS)
        searchable(text: text, isPresented: isPresented, placement: .toolbar, prompt: prompt)
            .searchToolbarBehavior(.minimize)
        #else
        searchable(text: text, isPresented: isPresented, prompt: prompt)
        #endif
    }

    /// Keeps bars such as the tab bar at the bottom of the screen, under the keyboard, instead of
    /// riding up above it. Inside a `NavigationStack`, apply it to the page, not the stack.
    func openChatStaysUnderKeyboard() -> some View {
        ignoresSafeArea(.keyboard, edges: .bottom)
    }

    /// Reports whether the software keyboard is on screen. Always `false` where there is none.
    func openChatKeyboardVisibility(_ isVisible: Binding<Bool>) -> some View {
        #if os(iOS)
        self
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isVisible.wrappedValue = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isVisible.wrappedValue = false
            }
        #else
        self
        #endif
    }

    /// Large navigation title that collapses into the bar on scroll, on iOS.
    @ViewBuilder
    func openChatLargeNavigationTitle() -> some View {
        #if os(iOS)
        toolbarTitleDisplayMode(.large)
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
        sheet(item: item) { content($0).openChatPageSheetSize() }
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
        sheet(isPresented: isPresented) { content().openChatPageSheetSize() }
        #endif
    }

    /// A sheet sizes to its content, and pages such as the artifact viewer have no size of their own.
    func openChatPageSheetSize() -> some View {
        frame(minWidth: 640, idealWidth: 900, maxWidth: .infinity, minHeight: 480, idealHeight: 680, maxHeight: .infinity)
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
