import Foundation
import SwiftUI

/// Tier 1 code block: language label, syntax colors, horizontal scroll, and one-tap Copy.
public struct CodeBlockView: View {
    public var language: String?
    public var code: String

    @Environment(\.chatTheme) private var theme
    @State private var didCopy = false
    @State private var isExpanded = false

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
                Button {
                    isExpanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .padding(.leading, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open full screen")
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
        .openChatFullScreenCover(isPresented: $isExpanded) {
            CodeViewerPage(language: language, code: code)
                .environment(\.chatTheme, theme)
        }
    }

    /// "Swift" for the viewer title, or "Code" when the language is unknown.
    static func displayLanguage(_ language: String?) -> String {
        let trimmed = language?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !trimmed.isEmpty else { return "Code" }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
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
    public var wrapsLines: Bool
    public var showsLineNumbers: Bool

    @Environment(\.chatTheme) private var theme

    public init(language: String?, code: String, wrapsLines: Bool = false, showsLineNumbers: Bool = true) {
        self.language = language
        self.code = code
        self.wrapsLines = wrapsLines
        self.showsLineNumbers = showsLineNumbers
    }

    private var lines: [String] {
        code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private var lineCount: Int {
        max(1, lines.count)
    }

    private var gutterWidth: CGFloat {
        CGFloat(String(lineCount).count) * 9
    }

    public var body: some View {
        ScrollView(wrapsLines ? [.vertical] : [.vertical, .horizontal]) {
            if wrapsLines {
                // Wrapped lines break the one-to-one match with a number column, so each line carries its own.
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            if showsLineNumbers {
                                Text("\(index + 1)")
                                    .foregroundStyle(theme.mutedTextColor)
                                    .frame(minWidth: gutterWidth, alignment: .trailing)
                                    .accessibilityHidden(true)
                            }
                            Text(CodeBlockView.highlight(line.isEmpty ? " " : line, language: language, theme: theme))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(theme.codeFont)
                .padding(16)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    if showsLineNumbers {
                        Text((1...lineCount).map(String.init).joined(separator: "\n"))
                            .foregroundStyle(theme.mutedTextColor)
                            .multilineTextAlignment(.trailing)
                            .accessibilityHidden(true)
                    }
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
}

/// Full-screen code page: "<Language> code", Close, Copy, and a menu for line wrapping and numbers.
struct CodeViewerPage: View {
    let language: String?
    let code: String

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var wrapsLines = false
    @State private var showsLineNumbers = true
    @State private var didCopy = false

    var body: some View {
        NavigationStack {
            CodeDocumentView(language: language, code: code, wrapsLines: wrapsLines, showsLineNumbers: showsLineNumbers)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.canvasColor.ignoresSafeArea())
                .navigationTitle("\(CodeBlockView.displayLanguage(language)) code")
                .openChatInlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            OpenChatPasteboard.copy(code)
                            didCopy = true
                        } label: {
                            Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        }
                        Menu {
                            Toggle("Wrap long lines", systemImage: "text.word.spacing", isOn: $wrapsLines)
                            Toggle("Line numbers", systemImage: "list.number", isOn: $showsLineNumbers)
                        } label: {
                            Label("More", systemImage: "ellipsis")
                        }
                    }
                }
        }
        .tint(theme.primaryTextColor)
    }
}
