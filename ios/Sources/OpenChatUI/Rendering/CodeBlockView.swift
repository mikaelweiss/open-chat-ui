import Foundation
import SwiftUI

/// Tier 1 code block: language label, syntax colors, horizontal scroll, and one-tap Copy.
public struct CodeBlockView: View {
    public var language: String?
    public var code: String

    @Environment(\.chatTheme) private var theme
    @State private var didCopy = false

    public init(language: String?, code: String) {
        self.language = language
        self.code = code
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(languageLabel)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryTextColor)
                Spacer()
                Button {
                    copy()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                        Text(didCopy ? "Copied" : "Copy")
                    }
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryTextColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(didCopy ? "Copied code" : "Copy code")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            Rectangle()
                .fill(theme.hairlineColor)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(highlighted)
                    .font(theme.codeFont)
                    .lineSpacing(3)
                    .fixedSize(horizontal: true, vertical: true)
                    .textSelection(.enabled)
                    .padding(14)
            }
        }
        .background(theme.codeBackgroundColor, in: RoundedRectangle(cornerRadius: theme.radii.codeBlock, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.radii.codeBlock, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }

    private var languageLabel: String {
        let trimmed = language?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? "Code" : trimmed.lowercased()
    }

    private var highlighted: AttributedString {
        Self.highlight(code, language: language, theme: theme)
    }

    static func highlight(_ code: String, language: String?, theme: ChatTheme) -> AttributedString {
        let palette = theme.syntaxPalette
        let tokens = SyntaxHighlighter.tokenize(code, language: SyntaxHighlighter.Language(label: language))
        var result = AttributedString()
        for token in tokens {
            var piece = AttributedString(token.text)
            piece.foregroundColor = palette.color(for: token.kind)
            if token.kind == .comment {
                piece.font = theme.bodyFont(size: theme.typography.codeSize, italic: true, monospaced: true)
            }
            result += piece
        }
        return result
    }

    private func copy() {
        OpenChatPasteboard.copy(code)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            didCopy = false
        }
    }
}

/// Full-screen code: line numbers in a muted gutter beside syntax-colored, selectable text that
/// scrolls both ways.
public struct CodeDocumentView: View {
    public var language: String?
    public var code: String

    @Environment(\.chatTheme) private var theme

    public init(language: String?, code: String) {
        self.language = language
        self.code = code
    }

    private var lineCount: Int {
        max(1, code.split(separator: "\n", omittingEmptySubsequences: false).count)
    }

    public var body: some View {
        ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: 14) {
                Text((1...lineCount).map(String.init).joined(separator: "\n"))
                    .foregroundStyle(theme.mutedTextColor)
                    .multilineTextAlignment(.trailing)
                    .accessibilityHidden(true)
                Text(CodeBlockView.highlight(code, language: language, theme: theme))
                    .textSelection(.enabled)
            }
            .font(theme.codeFont)
            .lineSpacing(3)
            .fixedSize()
            .padding(16)
        }
    }
}
