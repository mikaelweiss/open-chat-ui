import SwiftUI

/// Sheet header: circular glass button at the leading edge and a centered title.
struct SheetHeader<Trailing: View>: View {
    let title: String
    var leadingSystemImage: String = "xmark"
    var leadingLabel: String = "Close"
    let onLeading: @MainActor () -> Void
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.chatTheme) private var theme

    var body: some View {
        ZStack {
            Text(title)
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
                .lineLimit(1)
                .padding(.horizontal, 56)
            HStack {
                GlassEffectContainer {
                    GlassCircleButton(systemImage: leadingSystemImage, size: 36, accessibilityLabel: leadingLabel) {
                        onLeading()
                    }
                }
                Spacer()
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

extension SheetHeader where Trailing == EmptyView {
    init(title: String, leadingSystemImage: String = "xmark", leadingLabel: String = "Close", onLeading: @escaping @MainActor () -> Void) {
        self.init(title: title, leadingSystemImage: leadingSystemImage, leadingLabel: leadingLabel, onLeading: onLeading) {
            EmptyView()
        }
    }
}

/// Dark sheet body: header plus a scrolling column of grouped sections.
struct SheetScaffold<Content: View>: View {
    let title: String
    /// Defaults to dismissing the sheet.
    var onClose: (@MainActor () -> Void)?
    /// Pushed detail pages show a back chevron instead of a close button.
    var isPushed = false
    @ViewBuilder var content: () -> Content

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    init(title: String, onClose: (@MainActor () -> Void)? = nil, isPushed: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.onClose = onClose
        self.isPushed = isPushed
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: title,
                leadingSystemImage: isPushed ? "chevron.left" : "xmark",
                leadingLabel: isPushed ? "Back" : "Close"
            ) {
                if let onClose { onClose() } else { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.canvasColor.ignoresSafeArea())
        .presentationBackground(theme.canvasColor)
        .openChatHidesNavigationBar()
    }
}

/// A titled group of rows on a rounded card.
struct SheetSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: () -> Content

    @Environment(\.chatTheme) private var theme

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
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

struct SheetDivider: View {
    @Environment(\.chatTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.hairlineColor)
            .frame(height: 1)
            .padding(.leading, 16)
    }
}

/// Icon, title, optional subtitle, and a trailing accessory.
struct SheetRow<Accessory: View>: View {
    var systemImage: String?
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.chatTheme) private var theme

    var body: some View {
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

extension SheetRow where Accessory == EmptyView {
    init(systemImage: String? = nil, title: String, subtitle: String? = nil) {
        self.init(systemImage: systemImage, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Trailing chevron for rows that open a detail page.
struct DisclosureChevron: View {
    @Environment(\.chatTheme) private var theme

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(theme.mutedTextColor)
    }
}

struct SelectionCheckmark: View {
    let isSelected: Bool

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.accentColor)
            .opacity(isSelected ? 1 : 0)
            .accessibilityHidden(!isSelected)
    }
}

/// Rounded search field used in sheets.
struct SheetSearchField: View {
    let prompt: String
    @Binding var text: String

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.mutedTextColor)
            TextField(prompt, text: $text)
                .font(theme.bodyFont)
                .foregroundStyle(theme.primaryTextColor)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(theme.mutedTextColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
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
