import SwiftUI

/// Sheet page on a native navigation stack: inline title, system Close (or Back when pushed), and the
/// system scroll edge blur under the bar. A root page owns its stack, so pushed pages and
/// `NavigationLink`s inside it work without the presenter adding one.
public struct OpenChatSheet<Content: View, Trailing: View>: View {
    let title: String
    /// Defaults to dismissing the sheet.
    var onClose: (@MainActor () -> Void)?
    /// Pushed pages get the system back button instead of Close and live in the parent's stack.
    var isPushed = false
    /// Adds native search to the page's navigation bar.
    var search: Binding<String>?
    var searchPrompt = "Search"
    @ViewBuilder var content: () -> Content
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    public init(title: String, onClose: (@MainActor () -> Void)? = nil, isPushed: Bool = false, search: Binding<String>? = nil, searchPrompt: String = "Search", @ViewBuilder content: @escaping () -> Content, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.onClose = onClose
        self.isPushed = isPushed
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

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.canvasColor.ignoresSafeArea())
        .navigationTitle(title)
        .openChatInlineNavigationTitle()
        .modifier(OptionalSearch(text: search, prompt: searchPrompt))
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
    public init(title: String, onClose: (@MainActor () -> Void)? = nil, isPushed: Bool = false, search: Binding<String>? = nil, searchPrompt: String = "Search", @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, onClose: onClose, isPushed: isPushed, search: search, searchPrompt: searchPrompt, content: content) { EmptyView() }
    }
}

/// `.searchable` only when a binding is supplied.
private struct OptionalSearch: ViewModifier {
    let text: Binding<String>?
    let prompt: String

    func body(content: Content) -> some View {
        if let text {
            #if os(iOS)
            content.searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            #else
            content.searchable(text: text, prompt: prompt)
            #endif
        } else {
            content
        }
    }
}

/// A titled group of rows on a rounded card.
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
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(theme.captionFont.weight(.semibold))
                    .foregroundStyle(theme.secondaryTextColor)
                    .padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
                    .strokeBorder(theme.hairlineColor, lineWidth: 1)
            )
            if let footer {
                Text(footer)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .padding(.horizontal, 4)
            }
        }
    }
}

public struct OpenChatSheetDivider: View {
    public init() {}

    @Environment(\.chatTheme) private var theme

    public var body: some View {
        Rectangle()
            .fill(theme.hairlineColor)
            .frame(height: 1)
            .padding(.leading, 16)
    }
}

/// Icon, title, optional subtitle, and a trailing accessory.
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
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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
    }
}

/// Multiline labeled input card.
struct SheetTextInput: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var lineLimit: ClosedRange<Int> = 1...1

    @Environment(\.chatTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
                .padding(.horizontal, 4)
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(lineLimit)
                .font(theme.bodyFont)
                .foregroundStyle(theme.primaryTextColor)
                .padding(14)
                .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
                        .strokeBorder(theme.hairlineColor, lineWidth: 1)
                )
        }
    }
}
