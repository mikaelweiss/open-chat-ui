import Foundation

public enum TableAlignment: String, Sendable, Hashable {
    case none
    case leading
    case center
    case trailing
}

public struct MarkdownListItem: Sendable, Hashable {
    public var text: String
    /// `nil` for plain items, `true` or `false` for task list items.
    public var checkbox: Bool?
    public var children: [MarkdownBlock]

    public init(text: String, checkbox: Bool? = nil, children: [MarkdownBlock] = []) {
        self.text = text
        self.checkbox = checkbox
        self.children = children
    }
}

/// Block-level Markdown AST rendered by the Tier 1 text renderers.
public indirect enum MarkdownBlock: Sendable, Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case unorderedList([MarkdownListItem])
    case orderedList(start: Int, items: [MarkdownListItem])
    /// Rows are normalized to the header's column count.
    case table(header: [String], alignments: [TableAlignment], rows: [[String]])
    case codeBlock(language: String?, code: String)
    case blockquote([MarkdownBlock])
    case displayMath(String)
    case thematicBreak
}

/// Turns streamed or complete message text into blocks.
public protocol InlineBlockParser: Sendable {
    func parse(_ text: String) -> [MarkdownBlock]
}

/// Default Markdown parser covering the GitHub-flavored subset models produce,
/// plus `$$...$$` and `\[...\]` display math.
///
/// Partial input is expected while streaming: an unclosed fence or math block runs to the end.
public struct MarkdownBlockParser: InlineBlockParser {
    /// Nesting deeper than this (quotes, lists) is flattened into text.
    public var maxDepth: Int

    public init(maxDepth: Int = 12) {
        self.maxDepth = maxDepth
    }

    public func parse(_ text: String) -> [MarkdownBlock] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return parseLines(lines[...], depth: 0)
    }

    // MARK: - Blocks

    private func parseLines(_ lines: ArraySlice<String>, depth: Int) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = lines.startIndex

        func flushParagraph() {
            let text = paragraph.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph.removeAll()
        }

        while index < lines.endIndex {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if let fence = Self.fenceOpening(line) {
                flushParagraph()
                var codeLines: [String] = []
                index += 1
                while index < lines.endIndex {
                    let candidate = lines[index]
                    if Self.isFenceClosing(candidate, marker: fence.marker, length: fence.length) {
                        index += 1
                        break
                    }
                    codeLines.append(Self.removeIndent(candidate, upTo: fence.indent))
                    index += 1
                }
                blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
                continue
            }

            if let math = Self.displayMathOpening(trimmed) {
                flushParagraph()
                if let single = math.singleLine {
                    if !single.isEmpty { blocks.append(.displayMath(single)) }
                    index += 1
                    continue
                }
                var mathLines: [String] = []
                if !math.remainder.isEmpty { mathLines.append(math.remainder) }
                index += 1
                while index < lines.endIndex {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    index += 1
                    if candidate.hasSuffix(math.closer) {
                        let content = String(candidate.dropLast(math.closer.count)).trimmingCharacters(in: .whitespaces)
                        if !content.isEmpty { mathLines.append(content) }
                        break
                    }
                    mathLines.append(candidate)
                }
                blocks.append(.displayMath(mathLines.joined(separator: "\n")))
                continue
            }

            if let heading = Self.heading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if Self.isThematicBreak(trimmed) {
                flushParagraph()
                blocks.append(.thematicBreak)
                index += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoted: [String] = []
                while index < lines.endIndex {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = candidate.dropFirst()
                    if content.first == " " { content = content.dropFirst() }
                    quoted.append(String(content))
                    index += 1
                }
                if depth >= maxDepth {
                    blocks.append(.paragraph(quoted.joined(separator: "\n")))
                } else {
                    blocks.append(.blockquote(parseLines(quoted[...], depth: depth + 1)))
                }
                continue
            }

            if index + 1 < lines.endIndex, let alignments = Self.tableAlignments(lines[index + 1]) {
                let header = Self.tableCells(line)
                if header.count == alignments.count, line.contains("|") {
                    flushParagraph()
                    var rows: [[String]] = []
                    index += 2
                    while index < lines.endIndex {
                        let candidate = lines[index]
                        guard candidate.contains("|"), !candidate.trimmingCharacters(in: .whitespaces).isEmpty else { break }
                        var cells = Self.tableCells(candidate)
                        if cells.count > header.count { cells = Array(cells.prefix(header.count)) }
                        while cells.count < header.count { cells.append("") }
                        rows.append(cells)
                        index += 1
                    }
                    blocks.append(.table(header: header, alignments: alignments, rows: rows))
                    continue
                }
            }

            if let marker = Self.listMarker(line) {
                flushParagraph()
                let (block, next) = parseList(lines, from: index, first: marker, depth: depth)
                blocks.append(block)
                index = next
                continue
            }

            paragraph.append(line)
            index += 1
        }
        flushParagraph()
        return blocks
    }

    private func parseList(_ lines: ArraySlice<String>, from start: Int, first: ListMarker, depth: Int) -> (MarkdownBlock, Int) {
        var items: [MarkdownListItem] = []
        var currentText: [String] = []
        var childLines: [String] = []
        var index = start

        func flushItem() {
            guard !currentText.isEmpty || !childLines.isEmpty else { return }
            var text = currentText.joined(separator: " ")
            var checkbox: Bool?
            if text.hasPrefix("[ ] ") || text == "[ ]" {
                checkbox = false
                text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") || text == "[x]" || text == "[X]" {
                checkbox = true
                text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            }
            var children: [MarkdownBlock] = []
            if !childLines.isEmpty {
                let minIndent = childLines
                    .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    .map(Self.indentWidth)
                    .min() ?? 0
                let dedented = childLines.map { Self.removeIndent($0, upTo: minIndent) }
                if depth >= maxDepth {
                    let flat = dedented.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
                    if !flat.isEmpty { text += " " + flat }
                } else {
                    children = parseLines(dedented[...], depth: depth + 1)
                }
            }
            items.append(MarkdownListItem(text: text, checkbox: checkbox, children: children))
            currentText.removeAll()
            childLines.removeAll()
        }

        while index < lines.endIndex {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = Self.indentWidth(line)

            if trimmed.isEmpty {
                // A blank line continues the list only if the next content line belongs to it.
                var lookahead = index + 1
                while lookahead < lines.endIndex, lines[lookahead].trimmingCharacters(in: .whitespaces).isEmpty {
                    lookahead += 1
                }
                guard lookahead < lines.endIndex else { break }
                let next = lines[lookahead]
                let nextIndent = Self.indentWidth(next)
                if nextIndent > first.indent {
                    childLines.append("")
                    index += 1
                    continue
                }
                if let marker = Self.listMarker(next), marker.ordered == first.ordered, nextIndent == first.indent {
                    index += 1
                    continue
                }
                break
            }

            if let marker = Self.listMarker(line), indent <= first.indent + 1, indent + 1 >= first.indent {
                guard marker.ordered == first.ordered else { break }
                flushItem()
                currentText = [marker.content]
                index += 1
                continue
            }

            if indent > first.indent {
                childLines.append(line)
                index += 1
                continue
            }

            // Lazy continuation of the current item's text.
            if childLines.isEmpty, !currentText.isEmpty, Self.startsBlock(trimmed) == false {
                currentText.append(trimmed)
                index += 1
                continue
            }
            break
        }
        flushItem()
        let block: MarkdownBlock = first.ordered ? .orderedList(start: first.start, items: items) : .unorderedList(items)
        return (block, index)
    }

    // MARK: - Line classification

    private struct Fence {
        var marker: Character
        var length: Int
        var indent: Int
        var language: String?
    }

    private struct ListMarker {
        var ordered: Bool
        var start: Int
        var indent: Int
        var content: String
    }

    private struct MathOpening {
        var closer: String
        var singleLine: String?
        var remainder: String
    }

    private static func indentWidth(_ line: String) -> Int {
        var width = 0
        for character in line {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 4
            } else {
                break
            }
        }
        return width
    }

    private static func removeIndent(_ line: String, upTo count: Int) -> String {
        var removed = 0
        var index = line.startIndex
        while index < line.endIndex, removed < count {
            let character = line[index]
            if character == " " {
                removed += 1
            } else if character == "\t" {
                removed += 4
            } else {
                break
            }
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    private static func fenceOpening(_ line: String) -> Fence? {
        let indent = indentWidth(line)
        guard indent < 4 else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let length = trimmed.prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let info = trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces)
        if marker == "`", info.contains("`") { return nil }
        let language = info.split(separator: " ").first.map(String.init)
        return Fence(marker: marker, length: length, indent: indent, language: language?.isEmpty == false ? language : nil)
    }

    private static func isFenceClosing(_ line: String, marker: Character, length: Int) -> Bool {
        guard indentWidth(line) < 4 else { return false }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= length && trimmed.allSatisfy { $0 == marker }
    }

    private static func displayMathOpening(_ trimmed: String) -> MathOpening? {
        for (opener, closer) in [("$$", "$$"), ("\\[", "\\]")] where trimmed.hasPrefix(opener) {
            let rest = String(trimmed.dropFirst(opener.count))
            if rest.hasSuffix(closer), rest.count >= closer.count {
                let content = String(rest.dropLast(closer.count)).trimmingCharacters(in: .whitespaces)
                if !content.isEmpty {
                    return MathOpening(closer: closer, singleLine: content, remainder: "")
                }
                if rest.count == closer.count {
                    // "$$$$" or "\[\]": empty math, nothing to render.
                    return MathOpening(closer: closer, singleLine: "", remainder: "")
                }
            }
            if rest.contains(closer) {
                // Closer mid-line means inline math inside a paragraph, not a block.
                return nil
            }
            return MathOpening(closer: closer, singleLine: nil, remainder: rest.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    private static func heading(_ trimmed: String) -> (level: Int, text: String)? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // Strip an optional closing sequence of hashes.
        let trailing = text.reversed().prefix { $0 == "#" }.count
        if trailing > 0 {
            let candidate = text.dropLast(trailing)
            if candidate.isEmpty || candidate.last == " " {
                text = candidate.trimmingCharacters(in: .whitespaces)
            }
        }
        return (hashes, text)
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first, first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func listMarker(_ line: String) -> ListMarker? {
        let indent = indentWidth(line)
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        guard let first = trimmed.first else { return nil }
        if first == "-" || first == "*" || first == "+" {
            let rest = trimmed.dropFirst()
            guard rest.first == " " || rest.first == "\t" else { return nil }
            return ListMarker(ordered: false, start: 1, indent: indent, content: rest.trimmingCharacters(in: .whitespaces))
        }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        guard (1...9).contains(digits.count) else { return nil }
        let afterDigits = trimmed.dropFirst(digits.count)
        guard let delimiter = afterDigits.first, delimiter == "." || delimiter == ")" else { return nil }
        let rest = afterDigits.dropFirst()
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return ListMarker(ordered: true, start: Int(digits) ?? 1, indent: indent, content: rest.trimmingCharacters(in: .whitespaces))
    }

    private static func startsBlock(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("#") || trimmed.hasPrefix(">") || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            || trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") || isThematicBreak(trimmed)
    }

    private static func tableAlignments(_ line: String) -> [TableAlignment]? {
        guard line.contains("-") else { return nil }
        let cells = tableCells(line)
        guard !cells.isEmpty else { return nil }
        var alignments: [TableAlignment] = []
        for cell in cells {
            let leading = cell.hasPrefix(":")
            let trailing = cell.hasSuffix(":") && cell.count > 1
            let dashes = cell.drop { $0 == ":" }.reversed().drop { $0 == ":" }
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            switch (leading, trailing) {
            case (true, true): alignments.append(.center)
            case (true, false): alignments.append(.leading)
            case (false, true): alignments.append(.trailing)
            case (false, false): alignments.append(.none)
            }
        }
        // A lone "---" is a thematic break, not a one-column table.
        if cells.count == 1 && !line.contains("|") { return nil }
        return alignments
    }

    /// Splits a table row on unescaped pipes, dropping the optional outer pipes.
    private static func tableCells(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                if character != "|" { current.append("\\") }
                current.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        if trimmedLine.hasPrefix("|"), let first = cells.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            cells.removeFirst()
        }
        if trimmedLine.hasSuffix("|"), !trimmedLine.hasSuffix("\\|"), let last = cells.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            cells.removeLast()
        }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
