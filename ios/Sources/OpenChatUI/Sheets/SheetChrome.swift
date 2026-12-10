import SwiftUI

/// How a sheet lays out its content.
public enum OpenChatSheetLayout: Sendable {
    /// A native grouped list: put rows in `OpenChatSheetSection`s.
    case list
    /// Free-form content in a scroll view, for timelines, previews, and cards.
    case plain
}

/// Sheet page on a native navigation stack: inline title, system Close (or Back when pushed), and the
/// system scroll edge blur under the bar. A root page owns its stack, so pushed pages and
/// `NavigationLink`s inside it work without the presenter adding one.
public struct OpenChatSheet<Content: View, Trailing: View>: View {
    let title: String
    /// Defaults to dismissing the sheet.
    var onClose: (@MainActor () -> Void)?
    /// Pushed pages get the system back button instead of Close and live in the parent's stack.
    var isPushed = false
    var layout: OpenChatSheetLayout = .list
    /// Adds native search to the page's navigation bar.
    var search: Binding<String>?
    var searchPrompt = "Search"
    /// Puts the search field at the bottom of the sheet, near the keyboard, instead of under the title.
    var searchAtBottom = false
    @ViewBuilder var content: () -> Content
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    public init(title: String, onClose: (@MainActor () -> Void)? = nil, isPushed: Bool = false, layout: OpenChatSheetLayout = .list, search: Binding<String>? = nil, searchPrompt: String = "Search", searchAtBottom: Bool = false, @ViewBuilder content: @escaping () -> Content, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.searchAtBottom = searchAtBottom
        self.title = title
        self.onClose = onClose
        self.isPushed = isPushed
        self.layout = layout
        self.search = search
        self.searchPrompt = searchPrompt
        self.content = content
        self.trailing = trailing
    }

    public var body: some View {
        if isPushed {
            page
        } else {
            NavigationStack { page }
                .presentationBackground(theme.canvasColor)
        }
    }

    @ViewBuilder
    private var scrollingContent: some View {
        switch layout {
        case .list:
            Form {
                content()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        case .plain:
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
    }

    private var page: some View {
        scrollingContent
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.canvasColor.ignoresSafeArea())
        .navigationTitle(title)
        .openChatInlineNavigationTitle()
        .modifier(OptionalSearch(text: search, prompt: searchPrompt, atBottom: searchAtBottom))
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        if let onClose { onClose() } else { dismiss() }
                    }
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                trailing()
            }
        }
        .tint(theme.primaryTextColor)
    }
}

extension OpenChatSheet where Trailing == EmptyView {
    public init(title: String, onClose: (@MainActor () -> Void)? = nil, isPushed: Bool = false, layout: OpenChatSheetLayout = .list, search: Binding<String>? = nil, searchPrompt: String = "Search", searchAtBottom: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, onClose: onClose, isPushed: isPushed, layout: layout, search: search, searchPrompt: searchPrompt, searchAtBottom: searchAtBottom, content: content) { EmptyView() }
    }
}

/// `.searchable` only when a binding is supplied.
private struct OptionalSearch: ViewModifier {
    let text: Binding<String>?
    let prompt: String
    var atBottom = false

    func body(content: Content) -> some View {
        if let text {
            #if os(iOS)
            if atBottom {
                content.searchable(text: text, placement: .toolbar, prompt: prompt)
            } else {
                content.searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            }
            #else
            content.searchable(text: text, prompt: prompt)
            #endif
        } else {
            content
        }
    }
}

/// A titled group of rows on a rounded card.
/// A native grouped-list section: optional header and footer, rows on the theme's surface color.
public struct OpenChatSheetSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: () -> Content

    @Environment(\.chatTheme) private var theme

    public init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    public var body: some View {
        Section {
            content()
                .listRowBackground(theme.surfaceColor)
        } header: {
            if let title {
                Text(title)
                    .font(theme.bodyFont(size: 15, weight: .semibold))
                    .foregroundStyle(theme.secondaryTextColor)
                    .textCase(nil)
            }
        } footer: {
            if let footer {
                Text(footer)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
            }
        }
        .listRowSeparatorTint(theme.hairlineColor)
    }
}

/// A list row: icon, title, optional subtitle, and a trailing accessory.
public struct OpenChatSheetRow<Accessory: View>: View {
    var systemImage: String?
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    public init(systemImage: String? = nil, title: String, subtitle: String? = nil, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.accessory = accessory
    }

    @Environment(\.chatTheme) private var theme

    public var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 16))
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                if let subtitle {
                    Text(subtitle)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension OpenChatSheetRow where Accessory == EmptyView {
    public init(systemImage: String? = nil, title: String, subtitle: String? = nil) {
        self.init(systemImage: systemImage, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Trailing chevron for rows that open a detail page.
public struct DisclosureChevron: View {
    public init() {}

    @Environment(\.chatTheme) private var theme

    public var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(theme.mutedTextColor)
    }
}

public struct SelectionCheckmark: View {
    let isSelected: Bool

    public init(isSelected: Bool) {
        self.isSelected = isSelected
    }

    @Environment(\.chatTheme) private var theme

    public var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.accentColor)
            .opacity(isSelected ? 1 : 0)
            .accessibilityHidden(!isSelected)
    }
}

/// White full-width capsule for a sheet's main action.
struct SheetPrimaryButton: View {
    let title: String
    var systemImage: String?
    var isEnabled = true
    let action: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
            .font(theme.bodyFont.weight(.semibold))
            .foregroundStyle(theme.primaryActionForeground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(theme.primaryActionFill.opacity(isEnabled ? 1 : 0.4), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}

/// A labeled text field as its own list section.
struct SheetTextInput: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var lineLimit: ClosedRange<Int> = 1...1
    var footer: String?

    @Environment(\.chatTheme) private var theme

    var body: some View {
        OpenChatSheetSection(label, footer: footer) {
            TextField(prompt, text: $text, prompt: Text(prompt), axis: .vertical)
                .labelsHidden()
                .lineLimit(lineLimit)
                .font(theme.bodyFont)
                .foregroundStyle(theme.primaryTextColor)
                .padding(.vertical, 4)
        }
    }
}
