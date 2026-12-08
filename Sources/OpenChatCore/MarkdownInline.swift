import Foundation

/// Inline Markdown tokens inside a paragraph, heading, list item, or table cell.
public indirect enum MarkdownInline: Sendable, Hashable {
    case text(String)
    case strong([MarkdownInline])
    case emphasis([MarkdownInline])
    case strikethrough([MarkdownInline])
    case code(String)
    case link(text: String, url: String)
    case inlineMath(String)
}

/// Tokenizes inline Markdown. Unmatched delimiters stay literal text.
///
/// Searches for closers are cached per delimiter, so hostile input such as long runs of `*`
/// or `$` stays close to linear instead of quadratic.
public struct MarkdownInlineParser: Sendable {
    public var maxDepth: Int

    public init(maxDepth: Int = 8) {
        self.maxDepth = maxDepth
    }

    public func parse(_ text: String) -> [MarkdownInline] {
        parse(Array(text), depth: 0)
    }

    /// The text with all formatting removed, for search and outlines.
    public static func plainText(_ inlines: [MarkdownInline]) -> String {
        inlines.map { inline in
            switch inline {
            case .text(let value), .code(let value), .inlineMath(let value): return value
            case .strong(let children), .emphasis(let children), .strikethrough(let children): return plainText(children)
            case .link(let text, _): return text
            }
        }.joined()
    }

    private func parse(_ chars: [Character], depth: Int) -> [MarkdownInline] {
        var result: [MarkdownInline] = []
        var buffer = ""
        var index = 0
        var failedClosers: Set<String> = []

        func flush() {
            if !buffer.isEmpty {
                if case .text(let previous)? = result.last {
                    result[result.count - 1] = .text(previous + buffer)
                } else {
                    result.append(.text(buffer))
                }
                buffer = ""
            }
        }

        func emit(_ inline: MarkdownInline) {
            flush()
            result.append(inline)
        }

        func matches(_ pattern: [Character], at position: Int) -> Bool {
            guard position >= 0, position + pattern.count <= chars.count else { return false }
            for offset in 0..<pattern.count where chars[position + offset] != pattern[offset] {
                return false
            }
            return true
        }

        /// First unescaped occurrence of `pattern` at or after `start`.
        func find(_ pattern: [Character], from start: Int, key: String) -> Int? {
            guard !failedClosers.contains(key) else { return nil }
            var position = start
            let skipsEscapes = pattern.first != "\\"
            while position + pattern.count <= chars.count {
                if skipsEscapes, chars[position] == "\\" {
                    position += 2
                    continue
                }
                if matches(pattern, at: position) { return position }
                position += 1
            }
            failedClosers.insert(key)
            return nil
        }

        while index < chars.count {
            let character = chars[index]

            // Inline math with \( ... \)
            if character == "\\", matches(["\\", "("], at: index) {
                if let close = find(["\\", ")"], from: index + 2, key: "\\)") {
                    emit(.inlineMath(String(chars[(index + 2)..<close]).trimmingCharacters(in: .whitespaces)))
                    index = close + 2
                    continue
                }
            }

            if character == "\\", index + 1 < chars.count, chars[index + 1].isPunctuation || chars[index + 1].isSymbol {
                buffer.append(chars[index + 1])
                index += 2
                continue
            }

            if character == "`" {
                var run = 0
                while index + run < chars.count, chars[index + run] == "`" { run += 1 }
                let fence = Array(repeating: Character("`"), count: run)
                var search = index + run
                var closing: Int?
                if !failedClosers.contains("`\(run)") {
                    while search + run <= chars.count {
                        if matches(fence, at: search) {
                            let afterIsTick = search + run < chars.count && chars[search + run] == "`"
                            if !afterIsTick {
                                closing = search
                                break
                            }
                            while search < chars.count, chars[search] == "`" { search += 1 }
                            continue
                        }
                        search += 1
                    }
                    if closing == nil { failedClosers.insert("`\(run)") }
                }
                if let closing {
                    var code = String(chars[(index + run)..<closing])
                    if code.count >= 2, code.hasPrefix(" "), code.hasSuffix(" "), code.contains(where: { $0 != " " }) {
                        code = String(code.dropFirst().dropLast())
                    }
                    emit(.code(code))
                    index = closing + run
                } else {
                    buffer.append(contentsOf: String(fence))
                    index += run
                }
                continue
            }

            if character == "$" {
                if let (math, next) = parseDollarMath(chars, at: index, failedClosers: &failedClosers) {
                    emit(.inlineMath(math))
                    index = next
                    continue
                }
                buffer.append("$")
                index += 1
                continue
            }

            if character == "[" {
                if let (label, url, next) = parseLink(chars, at: index) {
                    emit(.link(text: label, url: url))
                    index = next
                    continue
                }
            }

            if depth < maxDepth, let delimiter = Self.delimiter(chars, at: index) {
                let canOpen = index + delimiter.count < chars.count && !chars[index + delimiter.count].isWhitespace
                let intraword = delimiter.first == "_" && index > 0 && (chars[index - 1].isLetter || chars[index - 1].isNumber)
                if canOpen, !intraword {
                    let pattern = Array(delimiter)
                    var search = index + delimiter.count
                    var closing: Int?
                    while let found = find(pattern, from: search, key: delimiter) {
                        let beforeIsSpace = chars[found - 1].isWhitespace
                        // A single delimiter must not be part of a double one, e.g. "*" inside "**".
                        let partOfLonger = delimiter.count == 1 && found + 1 < chars.count && chars[found + 1] == pattern[0]
                        if !beforeIsSpace, found > index + delimiter.count, !partOfLonger {
                            closing = found
                            break
                        }
                        search = found + (partOfLonger ? 2 : 1)
                    }
                    if let closing {
                        let inner = parse(Array(chars[(index + delimiter.count)..<closing]), depth: depth + 1)
                        switch delimiter {
                        case "**", "__": emit(.strong(inner))
                        case "~~": emit(.strikethrough(inner))
                        default: emit(.emphasis(inner))
                        }
                        index = closing + delimiter.count
                        continue
                    }
                }
                buffer.append(contentsOf: delimiter)
                index += delimiter.count
                continue
            }

            buffer.append(character)
            index += 1
        }
        flush()
        return result
    }

    private static func delimiter(_ chars: [Character], at index: Int) -> String? {
        let character = chars[index]
        let next: Character? = index + 1 < chars.count ? chars[index + 1] : nil
        switch character {
        case "*": return next == "*" ? "**" : "*"
        case "_": return next == "_" ? "__" : "_"
        case "~": return next == "~" ? "~~" : nil
        default: return nil
        }
    }

    /// `$...$` or `$$...$$`. Currency such as "$5 and $10" is left alone: the opener must be followed
    /// by a non-space, the closer preceded by a non-space, and the closer not followed by a digit.
    private func parseDollarMath(_ chars: [Character], at index: Int, failedClosers: inout Set<String>) -> (String, Int)? {
        let isDouble = index + 1 < chars.count && chars[index + 1] == "$"
        let width = isDouble ? 2 : 1
        let contentStart = index + width
        guard contentStart < chars.count, !chars[contentStart].isWhitespace, chars[contentStart] != "$" else { return nil }
        let key = isDouble ? "$$" : "$"
        guard !failedClosers.contains(key) else { return nil }
        var position = contentStart + 1
        while position + width <= chars.count {
            if chars[position] == "\\" {
                position += 2
                continue
            }
            let isCloser = isDouble
                ? (chars[position] == "$" && chars[position + 1] == "$")
                : (chars[position] == "$" && !(position + 1 < chars.count && chars[position + 1] == "$"))
            if isCloser {
                let afterIndex = position + width
                let followedByDigit = afterIndex < chars.count && chars[afterIndex].isNumber
                if !chars[position - 1].isWhitespace, !followedByDigit {
                    return (String(chars[contentStart..<position]), afterIndex)
                }
            }
            position += 1
        }
        failedClosers.insert(key)
        return nil
    }

    private func parseLink(_ chars: [Character], at index: Int) -> (String, String, Int)? {
        var position = index + 1
        var nesting = 0
        while position < chars.count {
            let character = chars[position]
            if character == "\\" {
                position += 2
                continue
            }
            if character == "[" { nesting += 1 }
            if character == "]" {
                if nesting == 0 { break }
                nesting -= 1
            }
            if character == "\n" { return nil }
            position += 1
        }
        guard position + 1 < chars.count, chars[position] == "]", chars[position + 1] == "(" else { return nil }
        let label = String(chars[(index + 1)..<position])
        var end = position + 2
        while end < chars.count, chars[end] != ")" {
            if chars[end].isWhitespace { return nil }
            end += 1
        }
        guard end < chars.count else { return nil }
        let url = String(chars[(position + 2)..<end])
        guard !url.isEmpty else { return nil }
        return (label, url, end + 1)
    }
}
