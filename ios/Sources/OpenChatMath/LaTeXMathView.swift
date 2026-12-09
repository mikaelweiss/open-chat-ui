import Foundation
import SwiftUI
import OpenChatUI

/// Native SwiftUI equation rendering for inline (`$...$`) and display (`$$...$$`) math.
///
/// Display math lays out fractions, roots, scripts, and big-operator limits as real stacks with
/// serif italic variables. Inline math stays a single `Text` so it flows inside a paragraph.
public struct LaTeXMathView: View {
    public enum Style: Sendable, Hashable {
        case inline
        case display
    }

    public var latex: String
    public var style: Style
    public var fontSize: CGFloat?

    @Environment(\.chatTheme) private var theme

    public init(_ latex: String, style: Style = .display, fontSize: CGFloat? = nil) {
        self.latex = latex
        self.style = style
        self.fontSize = fontSize
    }

    public var body: some View {
        let result = LaTeXParser.parse(latex)
        let baseSize = fontSize ?? CGFloat(theme.typography.bodySize)
        Group {
            switch style {
            case .inline:
                MathInlineText.text(for: result.nodes, size: baseSize, color: theme.primaryTextColor)
            case .display:
                let row = MathRow(nodes: result.nodes, size: baseSize * 1.18, isDisplay: true)
                    .fixedSize()
                    .padding(.vertical, 10)
                    .padding(.horizontal, 4)
                ViewThatFits(in: .horizontal) {
                    row
                    ScrollView(.horizontal, showsIndicators: false) { row }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(theme.primaryTextColor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MathPlainText.text(for: result.nodes))
    }
}

// MARK: - Display layout

enum MathFont {
    static func italic(_ size: CGFloat) -> Font { .system(size: size, design: .serif).italic() }
    static func upright(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
    static func scriptSize(for size: CGFloat) -> CGFloat { max(size * 0.68, 9) }
}

struct MathRow: View {
    let nodes: [MathNode]
    let size: CGFloat
    let isDisplay: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                let padding = MathSpacing.functionPadding(in: nodes, at: index)
                MathNodeView(node: node, size: size, isDisplay: isDisplay)
                    .padding(.leading, padding.leading ? size * 0.17 : 0)
                    .padding(.trailing, padding.trailing ? size * 0.17 : 0)
            }
        }
    }
}

struct MathNodeView: View {
    let node: MathNode
    let size: CGFloat
    let isDisplay: Bool

    private var ruleThickness: CGFloat { max(1, size * 0.055) }

    var body: some View {
        switch node {
        case .variable(let value):
            Text(verbatim: value).font(MathFont.italic(size))
        case .number(let value), .symbol(let value), .delimiter(let value):
            Text(verbatim: value).font(MathFont.upright(size))
        case .function(let name):
            Text(verbatim: name).font(MathFont.upright(size))
        case .text(let value):
            Text(verbatim: value).font(MathFont.upright(size))
        case .binary(let value):
            Text(verbatim: value).font(MathFont.upright(size)).padding(.horizontal, size * 0.22)
        case .space(let ems):
            Color.clear.frame(width: size * CGFloat(ems), height: 1)
        case .group(let nodes):
            MathRow(nodes: nodes, size: size, isDisplay: isDisplay)
        case .largeOperator(let symbol):
            Text(verbatim: symbol)
                .font(MathFont.upright(size * (isDisplay ? 1.6 : 1.2)))
                .padding(.horizontal, size * 0.08)
        case .fraction(let numerator, let denominator):
            fraction(numerator, denominator)
        case .root(let radicand, let index):
            root(radicand, index: index)
        case .scripts(let base, let superscript, let subscriptNodes):
            scripts(base: base, superscript: superscript, subscriptNodes: subscriptNodes)
        case .accent(let mark, let nodes):
            accent(mark, nodes)
        }
    }

    private func fraction(_ numerator: [MathNode], _ denominator: [MathNode]) -> some View {
        let partSize = isDisplay ? size * 0.92 : MathFont.scriptSize(for: size)
        return VStack(spacing: size * 0.12) {
            MathRow(nodes: numerator, size: partSize, isDisplay: isDisplay)
            Rectangle()
                .frame(height: ruleThickness)
                .frame(maxWidth: .infinity)
            MathRow(nodes: denominator, size: partSize, isDisplay: isDisplay)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, size * 0.12)
    }

    private func root(_ radicand: [MathNode], index: [MathNode]?) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            if let index {
                MathRow(nodes: index, size: size * 0.5, isDisplay: isDisplay)
                    .padding(.bottom, size * 0.55)
                    .padding(.trailing, -size * 0.25)
            }
            Text(verbatim: "√")
                .font(MathFont.upright(size * 1.1))
            MathRow(nodes: radicand, size: size, isDisplay: isDisplay)
                .padding(.top, size * 0.14)
                .padding(.horizontal, size * 0.06)
                .overlay(alignment: .top) {
                    Rectangle().frame(height: ruleThickness)
                }
        }
    }

    @ViewBuilder
    private func scripts(base: MathNode, superscript: [MathNode]?, subscriptNodes: [MathNode]?) -> some View {
        let scriptSize = MathFont.scriptSize(for: size)
        if isDisplay && base.takesLimitsInDisplay {
            VStack(spacing: size * 0.04) {
                if let superscript {
                    MathRow(nodes: superscript, size: scriptSize, isDisplay: false)
                }
                MathNodeView(node: base, size: size, isDisplay: isDisplay)
                if let subscriptNodes {
                    MathRow(nodes: subscriptNodes, size: scriptSize, isDisplay: false)
                }
            }
            .padding(.horizontal, size * 0.06)
        } else {
            HStack(alignment: .center, spacing: size * 0.04) {
                MathNodeView(node: base, size: size, isDisplay: isDisplay)
                // Equal-height slots keep the stack centered on the base, so the superscript sits
                // above the center line and the subscript below it.
                VStack(alignment: .leading, spacing: size * 0.18) {
                    scriptSlot(superscript, size: scriptSize)
                    scriptSlot(subscriptNodes, size: scriptSize)
                }
            }
        }
    }

    @ViewBuilder
    private func scriptSlot(_ nodes: [MathNode]?, size scriptSize: CGFloat) -> some View {
        if let nodes {
            MathRow(nodes: nodes, size: scriptSize, isDisplay: false)
        } else {
            Color.clear.frame(width: 0, height: scriptSize * 0.8)
        }
    }

    @ViewBuilder
    private func accent(_ mark: String, _ nodes: [MathNode]) -> some View {
        let content = MathRow(nodes: nodes, size: size, isDisplay: isDisplay)
        if mark == "\u{0305}" {
            content
                .padding(.top, size * 0.12)
                .overlay(alignment: .top) { Rectangle().frame(height: ruleThickness) }
        } else {
            VStack(spacing: -size * 0.45) {
                Text(verbatim: MathInlineText.spacingAccent(for: mark))
                    .font(MathFont.upright(size * 0.8))
                content
            }
        }
    }
}

// MARK: - Inline text

/// Builds inline math as one `Text`, using smaller raised or lowered runs for scripts and fractions.
enum MathInlineText {
    static func text(for latex: String, size: CGFloat, color: Color) -> Text {
        text(for: LaTeXParser.parse(latex).nodes, size: size, color: color)
    }

    static func text(for nodes: [MathNode], size: CGFloat, color: Color) -> Text {
        join(spaced(nodes, size: size))
            .foregroundStyle(color)
    }

    private static func join(_ parts: [Text]) -> Text {
        guard var result = parts.first else { return Text(verbatim: "") }
        for part in parts.dropFirst() {
            result = Text("\(result)\(part)")
        }
        return result
    }

    private static func row(_ nodes: [MathNode], size: CGFloat) -> Text {
        join(spaced(nodes, size: size))
    }

    /// Each node's text, with thin spaces around function names.
    private static func spaced(_ nodes: [MathNode], size: CGFloat) -> [Text] {
        var parts: [Text] = []
        for (index, node) in nodes.enumerated() {
            let padding = MathSpacing.functionPadding(in: nodes, at: index)
            if padding.leading { parts.append(Text(verbatim: "\u{2009}").font(MathFont.upright(size))) }
            parts.append(text(for: node, size: size))
            if padding.trailing { parts.append(Text(verbatim: "\u{2009}").font(MathFont.upright(size))) }
        }
        return parts
    }

    private static func text(for node: MathNode, size: CGFloat) -> Text {
        let scriptSize = MathFont.scriptSize(for: size)
        switch node {
        case .variable(let value):
            return Text(verbatim: value).font(MathFont.italic(size))
        case .number(let value), .symbol(let value), .delimiter(let value), .function(let value), .text(let value), .largeOperator(let value):
            return Text(verbatim: value).font(MathFont.upright(size))
        case .binary(let value):
            return Text(verbatim: "\u{2009}\(value)\u{2009}").font(MathFont.upright(size))
        case .space(let ems):
            return Text(verbatim: ems >= 1 ? "\u{2003}" : "\u{2009}")
        case .group(let nodes):
            return row(nodes, size: size)
        case .fraction(let numerator, let denominator):
            let top = row(numerator, size: scriptSize).baselineOffset(size * 0.32)
            let bottom = row(denominator, size: scriptSize)
            return join([top, Text(verbatim: "\u{2044}").font(MathFont.upright(size)), bottom])
        case .root(let radicand, let index):
            var parts: [Text] = []
            if let index {
                parts.append(row(index, size: scriptSize * 0.85).baselineOffset(size * 0.4))
            }
            parts.append(Text(verbatim: "√").font(MathFont.upright(size)))
            let needsParentheses = radicand.count > 1
            if needsParentheses { parts.append(Text(verbatim: "(").font(MathFont.upright(size))) }
            parts.append(row(radicand, size: size))
            if needsParentheses { parts.append(Text(verbatim: ")").font(MathFont.upright(size))) }
            return join(parts)
        case .scripts(let base, let superscript, let subscriptNodes):
            var parts = [text(for: base, size: size)]
            if let subscriptNodes {
                parts.append(row(subscriptNodes, size: scriptSize).baselineOffset(-size * 0.22))
            }
            if let superscript {
                parts.append(row(superscript, size: scriptSize).baselineOffset(size * 0.42))
            }
            return join(parts)
        case .accent(let mark, let nodes):
            let plain = MathPlainText.text(for: nodes)
            if plain.count == 1 {
                let isVariable: Bool
                if case .variable? = nodes.first { isVariable = true } else { isVariable = false }
                return Text(verbatim: plain + mark).font(isVariable ? MathFont.italic(size) : MathFont.upright(size))
            }
            return row(nodes, size: size)
        }
    }

    /// Standalone glyphs for accents drawn above display math.
    static func spacingAccent(for combining: String) -> String {
        switch combining {
        case "\u{0302}": return "ˆ"
        case "\u{20D7}": return "→"
        case "\u{0307}": return "˙"
        case "\u{0308}": return "¨"
        case "\u{0303}": return "˜"
        case "\u{030C}": return "ˇ"
        case "\u{0306}": return "˘"
        case "\u{0301}": return "´"
        case "\u{0300}": return "`"
        default: return "ˆ"
        }
    }
}
