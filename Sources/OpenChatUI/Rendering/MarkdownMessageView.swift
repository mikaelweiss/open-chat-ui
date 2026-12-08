import Foundation
import SwiftUI

/// Tier 1 Markdown renderer for assistant prose.
///
/// Parses with `MarkdownBlockParser` from `OpenChatCore`, so partial streamed text renders as it
/// arrives. Math is delegated to the registry's math renderer when `OpenChatMath` is registered and
/// falls back to monospace source text otherwise.
public struct MarkdownMessageView: View {
    public var text: String
    /// Find-in-session query to highlight.
    public var highlight: String?

    @Environment(\.chatTheme) private var theme

    public init(text: String, highlight: String? = nil) {
        self.text = text
        self.highlight = highlight
    }

    public var body: some View {
        let blocks = MarkdownBlockParser().parse(text)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block, highlight: highlight, depth: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let highlight: String?
    let depth: Int

    @Environment(\.chatTheme) private var theme
    @Environment(\.capabilityViewRegistry) private var registry

    private func renderer(size: Double? = nil, weight: Font.Weight = .regular, color: Color? = nil) -> MarkdownInlineRenderer {
        MarkdownInlineRenderer(
            theme: theme,
            math: registry?.mathRenderers,
            highlight: highlight,
            fontSize: size ?? theme.typography.bodySize,
            weight: weight,
            color: color ?? theme.primaryTextColor
        )
    }

    var body: some View {
        switch block {
        case .heading(let level, let text):
            renderer(size: headingSize(level), weight: .semibold)
                .text(text)
                .lineSpacing(2)
                .padding(.top, level <= 2 ? 6 : 2)
                .accessibilityAddTraits(.isHeader)

        case .paragraph(let text):
            renderer()
                .text(text)
                .lineSpacing(theme.typography.bodyLineSpacing)
                .fixedSize(horizontal: false, vertical: true)

        case .unorderedList(let items):
            listView(items: items, marker: { _ in "•" })

        case .orderedList(let start, let items):
            listView(items: items, marker: { index in "\(start + index)." })

        case .table(let header, let alignments, let rows):
            MarkdownTableView(header: header, alignments: alignments, rows: rows, highlight: highlight)

        case .codeBlock(let language, let code):
            CodeBlockView(language: language, code: code)

        case .blockquote(let children):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(theme.separatorColor)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        nested(child)
                    }
                }
                .foregroundStyle(theme.secondaryTextColor)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .displayMath(let latex):
            DisplayMathView(latex: latex)

        case .thematicBreak:
            Rectangle()
                .fill(theme.separatorColor)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    /// Recursion goes through `AnyView` so the view type stays finite.
    private func nested(_ child: MarkdownBlock) -> AnyView {
        AnyView(MarkdownBlockView(block: child, highlight: highlight, depth: depth + 1))
    }

    private func headingSize(_ level: Int) -> Double {
        let body = theme.typography.bodySize
        switch level {
        case 1: return body * 1.4
        case 2: return body * 1.25
        case 3: return body * 1.1
        default: return body
        }
    }

    private func listView(items: [MarkdownListItem], marker: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let checked = item.checkbox {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: theme.typography.bodySize * 0.95))
                            .foregroundStyle(checked ? theme.accentColor : theme.secondaryTextColor)
                            .accessibilityLabel(checked ? "Done" : "Not done")
                    } else {
                        Text(marker(index))
                            .font(theme.bodyFont)
                            .foregroundStyle(theme.secondaryTextColor)
                            .monospacedDigit()
                            .frame(minWidth: 14, alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        renderer(color: item.checkbox == true ? theme.secondaryTextColor : nil)
                            .text(item.text)
                            .strikethrough(item.checkbox == true, color: theme.mutedTextColor)
                            .lineSpacing(theme.typography.bodyLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(item.children.enumerated()), id: \.offset) { _, child in
                            nested(child)
                        }
                    }
                }
            }
        }
    }
}

/// Header row, divider, and body rows in a horizontally scrolling grid with per-column alignment.
struct MarkdownTableView: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]
    let highlight: String?

    @Environment(\.chatTheme) private var theme
    @Environment(\.capabilityViewRegistry) private var registry

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { column, cell in
                        cellText(cell, weight: .semibold)
                            .gridColumnAlignment(horizontalAlignment(column))
                    }
                }
                Rectangle()
                    .fill(theme.separatorColor)
                    .frame(height: 1)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            cellText(cell, weight: .regular)
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }

    private func cellText(_ source: String, weight: Font.Weight) -> some View {
        MarkdownInlineRenderer(
            theme: theme,
            math: registry?.mathRenderers,
            highlight: highlight,
            fontSize: theme.typography.bodySize * 0.92,
            weight: weight,
            color: theme.primaryTextColor
        )
        .text(source)
        .fixedSize()
    }

    private func horizontalAlignment(_ column: Int) -> HorizontalAlignment {
        guard alignments.indices.contains(column) else { return .leading }
        switch alignments[column] {
        case .none, .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

/// Display math via the registered renderer, or a monospace fallback that scrolls horizontally.
struct DisplayMathView: View {
    let latex: String

    @Environment(\.chatTheme) private var theme
    @Environment(\.capabilityViewRegistry) private var registry

    var body: some View {
        if let display = registry?.mathRenderers?.display {
            display(latex, theme)
                .frame(maxWidth: .infinity)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: latex)
                    .font(theme.codeFont)
                    .foregroundStyle(theme.secondaryTextColor)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
            .accessibilityLabel("Math: \(latex)")
        }
    }
}
