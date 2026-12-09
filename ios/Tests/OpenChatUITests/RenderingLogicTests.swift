import Foundation
import Testing
@testable import OpenChatUI

@Suite("SyntaxHighlighter")
struct SyntaxHighlighterTests {
    private func kinds(_ code: String, _ language: SyntaxHighlighter.Language) -> [SyntaxTokenKind: [String]] {
        Dictionary(grouping: SyntaxHighlighter.tokenize(code, language: language), by: \.kind).mapValues { $0.map(\.text) }
    }

    @Test("Token text always reassembles to the original input", arguments: [
        "func f() { let s = \"a // b\"; return 1.5 } // done",
        "\"unterminated string\nlet x = 1",
        "/* never closed",
        "\"\"\"\nmulti\n\"\"\"",
        "echo $HOME # comment\nfoo#notcomment",
        "{\"a\": [1, true, null]}",
        "",
        "emoji 🧪 and ünïcödé"
    ])
    func roundTrips(code: String) {
        for language in SyntaxHighlighter.Language.allCases {
            let joined = SyntaxHighlighter.tokenize(code, language: language).map(\.text).joined()
            #expect(joined == code, "language \(language)")
        }
    }

    @Test("Swift keywords, types, strings, numbers, comments, and attributes are classified")
    func swiftClassification() {
        let result = kinds("@MainActor func load(count: Int) -> String { return \"x\" + 42 } // note", .swift)
        #expect(result[.keyword] == ["@MainActor", "func", "return"])
        #expect(result[.type] == ["Int", "String"])
        #expect(result[.string] == ["\"x\""])
        #expect(result[.number] == ["42"])
        #expect(result[.comment] == ["// note"])
    }

    @Test("Comment markers inside strings stay part of the string")
    func commentInsideString() {
        let result = kinds("let url = \"https://example.com\"", .swift)
        #expect(result[.string] == ["\"https://example.com\""])
        #expect(result[.comment] == nil)
    }

    @Test("Bash treats # as a comment only at a word boundary and colors variables")
    func bash() {
        let result = kinds("echo $HOME a#b # trailing", .bash)
        #expect(result[.comment] == ["# trailing"])
        #expect(result[.type] == ["$HOME"])
    }

    @Test("Fence labels map to languages, unknown labels to plain")
    func labels() {
        #expect(SyntaxHighlighter.Language(label: "TS") == .javascript)
        #expect(SyntaxHighlighter.Language(label: "py") == .python)
        #expect(SyntaxHighlighter.Language(label: "zsh") == .bash)
        #expect(SyntaxHighlighter.Language(label: "cobol") == .plain)
        #expect(SyntaxHighlighter.Language(label: nil) == .plain)
        #expect(SyntaxHighlighter.tokenize("x = 1", language: .plain) == [SyntaxToken(.plain, "x = 1")])
    }
}

@Suite("FindInSessionState")
struct FindInSessionStateTests {
    @Test("Steps through every match across messages and wraps at both ends")
    func cycles() {
        var state = FindInSessionState()
        state.update([
            SessionSearchMatch(itemID: "a", role: .user, snippet: "", matchCount: 2),
            SessionSearchMatch(itemID: "b", role: .assistant, snippet: "", matchCount: 1)
        ])
        #expect(state.total == 3)
        #expect(state.label == "1 of 3")
        #expect(state.currentItemID == "a")
        state.next()
        #expect(state.currentItemID == "a")
        state.next()
        #expect(state.label == "3 of 3")
        #expect(state.currentItemID == "b")
        state.next()
        #expect(state.label == "1 of 3")
        state.previous()
        #expect(state.label == "3 of 3")
    }

    @Test("No matches is safe to navigate and reads as No results")
    func empty() {
        var state = FindInSessionState()
        state.next()
        state.previous()
        #expect(state.total == 0)
        #expect(state.currentItemID == nil)
        #expect(state.label == "No results")
    }

    @Test("New results reset to the first match")
    func resets() {
        var state = FindInSessionState(matches: [SessionSearchMatch(itemID: "a", role: .user, snippet: "", matchCount: 3)])
        state.next()
        state.update([SessionSearchMatch(itemID: "b", role: .user, snippet: "", matchCount: 1)])
        #expect(state.label == "1 of 1")
        #expect(state.currentItemID == "b")
    }
}

@Suite("MarkdownPlainText")
struct MarkdownPlainTextTests {
    @Test("Markdown flattens to readable text without markup")
    func flattens() {
        let text = MarkdownPlainText.from("# Title\n\nSome **bold** and `code` with [a link](https://example.com).\n\n- one\n- two\n\n```swift\nlet x = 1\n```")
        #expect(text == "Title\n\nSome bold and code with a link.\n\n• one\n• two\n\nlet x = 1")
    }
}

@Suite("ArtifactExport")
struct ArtifactExportTests {
    @Test("Filenames lose path separators and reserved characters", arguments: [
        ("report.csv", "report.csv"),
        ("../../etc/passwd", "-..-etc-passwd"),
        ("a:b?c", "a-b-c"),
        ("...", "File"),
        ("", "File")
    ])
    func sanitizes(input: String, expected: String) {
        #expect(ArtifactExport.sanitizedFilename(input) == expected)
    }

    @Test("Inline and data files are written; remote URLs are skipped")
    func writesFiles() throws {
        let artifacts = [
            ArtifactItem(kind: .file, title: "Data", mimeType: "text/csv", filename: "data.csv", storage: .inline("a,b\n1,2")),
            ArtifactItem(kind: .file, title: "Same name", mimeType: "text/csv", filename: "data.csv", storage: .data(Data("x".utf8))),
            ArtifactItem(kind: .file, title: "Remote", mimeType: "text/csv", storage: .url(URL(string: "https://example.com/r.csv")!)),
            ArtifactItem(kind: .artifact, title: "Not a file", mimeType: "text/html", storage: .inline("<p></p>"))
        ]
        let urls = ArtifactExport.temporaryFiles(for: artifacts)
        #expect(urls.count == 2)
        #expect(Set(urls.map(\.lastPathComponent)).count == 2)
        #expect(try String(contentsOf: urls[0], encoding: .utf8) == "a,b\n1,2")
    }
}
