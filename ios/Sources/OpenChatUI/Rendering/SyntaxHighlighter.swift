import Foundation

public enum SyntaxTokenKind: Sendable, Hashable {
    case plain
    case keyword
    case string
    case comment
    case type
    case number
}

public struct SyntaxToken: Sendable, Hashable {
    public var kind: SyntaxTokenKind
    public var text: String

    public init(_ kind: SyntaxTokenKind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

/// A small single-pass highlighter for the languages models write most. It never fails:
/// unknown languages and malformed code come back as plain or partially colored text, and the
/// concatenated token text always equals the input.
public struct SyntaxHighlighter: Sendable {
    public enum Language: String, Sendable, Hashable, CaseIterable {
        case swift
        case json
        case python
        case javascript
        case bash
        case plain

        /// Maps a fence label such as `ts`, `sh`, or `py` to a language.
        public init(label: String?) {
            switch label?.lowercased().trimmingCharacters(in: .whitespaces) {
            case "swift": self = .swift
            case "json", "jsonc", "json5": self = .json
            case "python", "py", "python3": self = .python
            case "javascript", "js", "jsx", "typescript", "ts", "tsx", "mjs", "cjs": self = .javascript
            case "bash", "sh", "shell", "zsh", "console", "shellscript": self = .bash
            default: self = .plain
            }
        }

        var keywords: Set<String> {
            switch self {
            case .swift:
                return ["actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class", "continue",
                        "default", "defer", "do", "else", "enum", "extension", "fallthrough", "false", "fileprivate", "final",
                        "for", "func", "guard", "if", "import", "in", "init", "inout", "internal", "is", "let", "mutating",
                        "nil", "nonisolated", "open", "operator", "override", "private", "protocol", "public", "repeat",
                        "rethrows", "return", "self", "Self", "some", "static", "struct", "subscript", "super", "switch",
                        "throw", "throws", "true", "try", "typealias", "var", "where", "while", "weak", "lazy", "convenience"]
            case .json:
                return ["true", "false", "null"]
            case .python:
                return ["and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif", "else",
                        "except", "False", "finally", "for", "from", "global", "if", "import", "in", "is", "lambda", "None",
                        "nonlocal", "not", "or", "pass", "raise", "return", "self", "True", "try", "while", "with", "yield"]
            case .javascript:
                return ["async", "await", "break", "case", "catch", "class", "const", "continue", "default", "delete", "do",
                        "else", "export", "extends", "false", "finally", "for", "from", "function", "if", "import", "in",
                        "instanceof", "interface", "let", "new", "null", "of", "return", "static", "super", "switch", "this",
                        "throw", "true", "try", "type", "typeof", "undefined", "var", "void", "while", "yield"]
            case .bash:
                return ["if", "then", "else", "elif", "fi", "for", "while", "do", "done", "case", "esac", "in", "function",
                        "return", "export", "local", "echo", "cd", "sudo", "exit", "set", "unset", "source"]
            case .plain:
                return []
            }
        }

        var lineComment: String? {
            switch self {
            case .swift, .javascript: return "//"
            case .python, .bash: return "#"
            case .json, .plain: return nil
            }
        }

        var hasBlockComments: Bool {
            self == .swift || self == .javascript
        }

        var stringDelimiters: Set<Character> {
            switch self {
            case .swift, .json: return ["\""]
            case .python, .bash: return ["\"", "'"]
            case .javascript: return ["\"", "'", "`"]
            case .plain: return []
            }
        }

        var capitalizedIdentifiersAreTypes: Bool {
            self == .swift || self == .javascript || self == .python
        }
    }

    public init() {}

    public static func tokenize(_ code: String, language: Language) -> [SyntaxToken] {
        guard language != .plain else { return code.isEmpty ? [] : [SyntaxToken(.plain, code)] }
        let chars = Array(code)
        var tokens: [SyntaxToken] = []
        var plain = ""
        var index = 0
        let keywords = language.keywords

        func flushPlain() {
            if !plain.isEmpty {
                tokens.append(SyntaxToken(.plain, plain))
                plain = ""
            }
        }

        func emit(_ kind: SyntaxTokenKind, from start: Int, to end: Int) {
            flushPlain()
            tokens.append(SyntaxToken(kind, String(chars[start..<end])))
        }

        func matches(_ text: String, at position: Int) -> Bool {
            let needle = Array(text)
            guard position + needle.count <= chars.count else { return false }
            return Array(chars[position..<(position + needle.count)]) == needle
        }

        func isIdentifierStart(_ character: Character) -> Bool {
            character.isLetter || character == "_" || (language == .javascript && character == "$")
        }

        func isIdentifierBody(_ character: Character) -> Bool {
            isIdentifierStart(character) || character.isNumber
        }

        while index < chars.count {
            let character = chars[index]
            let previous: Character? = index > 0 ? chars[index - 1] : nil

            // Line comments. In bash, `#` only starts a comment at a word boundary.
            if let marker = language.lineComment, matches(marker, at: index),
               language != .bash || previous == nil || previous!.isWhitespace {
                var end = index
                while end < chars.count, chars[end] != "\n" { end += 1 }
                emit(.comment, from: index, to: end)
                index = end
                continue
            }

            if language.hasBlockComments, matches("/*", at: index) {
                var end = index + 2
                while end < chars.count, !matches("*/", at: end) { end += 1 }
                end = min(end + 2, chars.count)
                emit(.comment, from: index, to: end)
                index = end
                continue
            }

            // Triple-quoted strings in Swift and Python.
            if language == .swift || language == .python, matches("\"\"\"", at: index) {
                var end = index + 3
                while end < chars.count, !matches("\"\"\"", at: end) { end += 1 }
                end = min(end + 3, chars.count)
                emit(.string, from: index, to: end)
                index = end
                continue
            }

            if language.stringDelimiters.contains(character) {
                var end = index + 1
                while end < chars.count {
                    let current = chars[end]
                    if current == "\\" {
                        end += 2
                        continue
                    }
                    if current == character { end += 1; break }
                    // Unterminated single-line strings stop at the line end.
                    if current == "\n" && character != "`" { break }
                    end += 1
                }
                end = min(end, chars.count)
                emit(.string, from: index, to: end)
                index = end
                continue
            }

            if character.isNumber, previous.map({ !isIdentifierBody($0) }) ?? true {
                var end = index + 1
                while end < chars.count, chars[end].isHexDigit || chars[end] == "." || chars[end] == "_" || chars[end] == "x" || chars[end] == "X" {
                    // A dot followed by a non-digit is a member access, not a decimal point.
                    if chars[end] == "." && (end + 1 >= chars.count || !chars[end + 1].isNumber) { break }
                    end += 1
                }
                emit(.number, from: index, to: end)
                index = end
                continue
            }

            if language == .swift, character == "@", index + 1 < chars.count, isIdentifierStart(chars[index + 1]) {
                var end = index + 1
                while end < chars.count, isIdentifierBody(chars[end]) { end += 1 }
                emit(.keyword, from: index, to: end)
                index = end
                continue
            }

            if language == .bash, character == "$", index + 1 < chars.count, isIdentifierStart(chars[index + 1]) || chars[index + 1] == "{" {
                var end = index + 1
                while end < chars.count, isIdentifierBody(chars[end]) || chars[end] == "{" || chars[end] == "}" { end += 1 }
                emit(.type, from: index, to: end)
                index = end
                continue
            }

            if isIdentifierStart(character), previous.map({ !isIdentifierBody($0) }) ?? true {
                var end = index + 1
                while end < chars.count, isIdentifierBody(chars[end]) { end += 1 }
                let word = String(chars[index..<end])
                if keywords.contains(word) {
                    emit(.keyword, from: index, to: end)
                } else if language.capitalizedIdentifiersAreTypes, word.first?.isUppercase == true {
                    emit(.type, from: index, to: end)
                } else {
                    plain += word
                }
                index = end
                continue
            }

            plain.append(character)
            index += 1
        }
        flushPlain()
        return tokens
    }
}
