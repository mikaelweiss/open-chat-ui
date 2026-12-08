import Foundation
import SwiftUI
import OpenChatUI
#if os(iOS) && canImport(SafariServices)
import SafariServices
#endif

/// A URL that can drive `sheet(item:)`.
struct IdentifiedURL: Identifiable, Hashable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Small uppercase-free caption label used above fields inside cards.
struct CardFieldLabel: View {
    let text: String

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Text(text)
            .font(theme.captionFont.weight(.semibold))
            .foregroundStyle(theme.mutedTextColor)
    }
}

/// 1pt divider inside cards.
struct CardHairline: View {
    @Environment(\.chatTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.hairlineColor)
            .frame(height: 1)
    }
}

extension View {
    /// Full-screen cover on iOS, a sheet elsewhere.
    @ViewBuilder
    func cardFullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        sheet(item: item, content: content)
        #endif
    }

    /// Opens web links in an in-app Safari sheet on iOS and with the system handler elsewhere.
    func cardOpensWebLinks(_ link: Binding<IdentifiedURL?>) -> some View {
        modifier(WebLinkPresenter(link: link))
    }
}

private struct WebLinkPresenter: ViewModifier {
    @Binding var link: IdentifiedURL?

    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        #if os(iOS) && canImport(SafariServices)
        content.sheet(item: $link) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
        #else
        content.onChange(of: link) { _, newValue in
            guard let newValue else { return }
            openURL(newValue.url)
            link = nil
        }
        #endif
    }
}

#if os(iOS) && canImport(SafariServices)
/// In-app Safari for link previews and product pages.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

/// A favicon with a globe fallback, sized for a badge.
struct FaviconBadge: View {
    let url: URL

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Group {
            if let favicon = CardText.faviconURL(for: url) {
                AsyncImage(url: favicon) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fit)
                    } else {
                        globe
                    }
                }
            } else {
                globe
            }
        }
        .frame(width: 16, height: 16)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
    }

    private var globe: some View {
        Image(systemName: "globe")
            .font(.system(size: 12))
            .foregroundStyle(theme.mutedTextColor)
    }
}
