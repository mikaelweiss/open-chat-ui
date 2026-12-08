import Foundation
import SwiftUI

/// Turns inline Markdown into a single `Text`, so wrapping, selection, and links behave natively.
@MainActor
struct MarkdownInlineRenderer {
    var theme: ChatTheme
    var math: MathRendererSet?
    /// Find-in-session query to highlight, if any.
    var highlight: String?
    var fontSize: Double
    var weight: Font.Weight = .regular
    var color: Color

    private struct Style {
        var bold = false
        var italic = false
        var strikethrough = false
    }

    private enum Segment {
        case attributed(AttributedString)
        case text(Text)
    }

    func text(_ source: String) -> Text {
        text(MarkdownInlineParser().parse(source))
    }

    func text(_ inlines: [MarkdownInline]) -> Text {
        var segments: [Segment] = []
        var current = AttributedString()
        append(inlines, style: Style(), to: &current, segments: &segments)
        if !current.characters.isEmpty || segments.isEmpty {
            segments.append(.attributed(current))
        }
        var result: Text?
        for segment in segments {
            let piece: Text
            switch segment {
            case .attributed(var attributed):
                applyHighlight(to: &attributed)
                piece = Text(attributed)
            case .text(let text):
                piece = text
            }
            result = result.map { Text("\($0)\(piece)") } ?? piece
        }
        return result ?? Text(verbatim: "")
    }

    private func append(_ inlines: [MarkdownInline], style: Style, to current: inout AttributedString, segments: inout [Segment]) {
        for inline in inlines {
            switch inline {
            case .text(let value):
                current += run(value, style: style)
            case .strong(let children):
                var nested = style
                nested.bold = true
                append(children, style: nested, to: &current, segments: &segments)
            case .emphasis(let children):
                var nested = style
                nested.italic = true
                append(children, style: nested, to: &current, segments: &segments)
            case .strikethrough(let children):
                var nested = style
                nested.strikethrough = true
                append(children, style: nested, to: &current, segments: &segments)
            case .code(let value):
                var code = AttributedString(value)
                code.font = theme.bodyFont(size: fontSize * 0.9, weight: style.bold ? .semibold : .regular, monospaced: true)
                code.foregroundColor = color
                code.backgroundColor = theme.elevatedSurfaceColor
                current += code
            case .link(let label, let url):
                var link = run(label, style: style)
                if let destination = URL(string: url), let scheme = destination.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
                    link.link = destination
                    link.foregroundColor = theme.accentColor
                    link.underlineStyle = Text.LineStyle.single
                }
                current += link
            case .inlineMath(let latex):
                if let inline = math?.inline {
                    if !current.characters.isEmpty {
                        segments.append(.attributed(current))
                        current = AttributedString()
                    }
                    segments.append(.text(inline(latex, theme)))
                } else {
                    var fallback = AttributedString(latex)
                    fallback.font = theme.bodyFont(size: fontSize * 0.9, monospaced: true)
                    fallback.foregroundColor = theme.secondaryTextColor
                    current += fallback
                }
            }
        }
    }

    private func run(_ value: String, style: Style) -> AttributedString {
        var attributed = AttributedString(value)
        let resolvedWeight: Font.Weight = style.bold ? .semibold : weight
        attributed.font = theme.bodyFont(size: fontSize, weight: resolvedWeight, italic: style.italic)
        attributed.foregroundColor = color
        if style.strikethrough {
            attributed.strikethroughStyle = Text.LineStyle.single
        }
        return attributed
    }

    private func applyHighlight(to attributed: inout AttributedString) {
        guard let query = highlight?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else { return }
        Self.highlight(query, in: &attributed, color: theme.highlightColor)
    }

    static func highlight(_ query: String, in attributed: inout AttributedString, color: Color) {
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].backgroundColor = color
            searchStart = range.upperBound
        }
    }
}
