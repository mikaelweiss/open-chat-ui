import Foundation
import Testing
import OpenChatCore

@Suite("Markdown block parser")
struct MarkdownBlockParserTests {
    let parser = MarkdownBlockParser()

    @Test("Headings, paragraphs, and thematic breaks")
    func basics() {
        let blocks = parser.parse("# Title #\nLine one\nline two\n\n---\n####### not a heading\n#hashtag")
        #expect(blocks == [
            .heading(level: 1, text: "Title"),
            .paragraph("Line one\nline two"),
            .thematicBreak,
            .paragraph("####### not a heading\n#hashtag")
        ])
    }

    @Test("Table alignment row sets column alignment")
    func tableAlignment() {
        let blocks = parser.parse("| Name | Qty | Price | Note |\n|:-----|:---:|------:|------|\n| Apple | 2 | $1 | ok |")
        #expect(blocks == [
            .table(
                header: ["Name", "Qty", "Price", "Note"],
                alignments: [.leading, .center, .trailing, .none],
                rows: [["Apple", "2", "$1", "ok"]]
            )
        ])
    }

    @Test("Ragged rows are padded or trimmed to the header width")
    func raggedRows() {
        let blocks = parser.parse("A | B | C\n--- | --- | ---\n1 | 2\n1 | 2 | 3 | 4")
        #expect(blocks == [.table(header: ["A", "B", "C"], alignments: [.none, .none, .none], rows: [["1", "2", ""], ["1", "2", "3"]])])
    }

    @Test("Escaped pipes stay inside a cell")
    func escapedPipes() {
        let blocks = parser.parse("| Expr | Meaning |\n|---|---|\n| a \\| b | either |")
        #expect(blocks == [.table(header: ["Expr", "Meaning"], alignments: [.none, .none], rows: [["a | b", "either"]])])
    }

    @Test("A header without a matching alignment row is not a table")
    func notATable() {
        let blocks = parser.parse("a | b\n--- | --- | ---")
        #expect(blocks.contains { if case .table = $0 { return true } else { return false } } == false)
    }

    @Test("Fenced code keeps its language and content verbatim")
    func fencedCode() {
        let blocks = parser.parse("```swift\nlet x = 1\n\n# not heading\n```\nAfter\n~~~\nplain\n~~~")
        #expect(blocks == [
            .codeBlock(language: "swift", code: "let x = 1\n\n# not heading"),
            .paragraph("After"),
            .codeBlock(language: nil, code: "plain")
        ])
    }

    @Test("An unclosed fence runs to the end while streaming")
    func unclosedFence() {
        let blocks = parser.parse("Intro\n```python\nprint('hi')\nfor i in")
        #expect(blocks == [.paragraph("Intro"), .codeBlock(language: "python", code: "print('hi')\nfor i in")])
    }

    @Test("A shorter fence doesn't close a longer one")
    func fenceLengths() {
        let blocks = parser.parse("````\n```\ninner\n```\n````")
        #expect(blocks == [.codeBlock(language: nil, code: "```\ninner\n```")])
    }

    @Test("Nested lists and task checkboxes")
    func nestedLists() {
        let blocks = parser.parse("- [ ] Buy milk\n- [x] Call Sam\n  - child one\n  - child two\n- Plain\n\n3. Third\n4. Fourth")
        #expect(blocks == [
            .unorderedList([
                MarkdownListItem(text: "Buy milk", checkbox: false),
                MarkdownListItem(text: "Call Sam", checkbox: true, children: [
                    .unorderedList([MarkdownListItem(text: "child one"), MarkdownListItem(text: "child two")])
                ]),
                MarkdownListItem(text: "Plain")
            ]),
            .orderedList(start: 3, items: [MarkdownListItem(text: "Third"), MarkdownListItem(text: "Fourth")])
        ])
    }

    @Test("Lazy continuation lines join the list item")
    func lazyContinuation() {
        let blocks = parser.parse("1. First line\ncontinues here\n2. Second")
        #expect(blocks == [.orderedList(start: 1, items: [MarkdownListItem(text: "First line continues here"), MarkdownListItem(text: "Second")])])
    }

    @Test("Blockquotes parse their contents as blocks")
    func blockquote() {
        let blocks = parser.parse("> # Note\n> Be careful\n>\n> - one")
        #expect(blocks == [.blockquote([.heading(level: 1, text: "Note"), .paragraph("Be careful"), .unorderedList([MarkdownListItem(text: "one")])])])
    }

    @Test("Display math on one line, across lines, and with brackets")
    func displayMath() {
        let blocks = parser.parse("$$E = mc^2$$\n\n$$\n\\int_0^1 x\\,dx\n= \\frac{1}{2}\n$$\n\\[\na^2 + b^2\n\\]")
        #expect(blocks == [
            .displayMath("E = mc^2"),
            .displayMath("\\int_0^1 x\\,dx\n= \\frac{1}{2}"),
            .displayMath("a^2 + b^2")
        ])
    }

    @Test("Hostile input never crashes")
    func hostileInput() {
        let inputs = [
            String(repeating: ">", count: 5_000) + " deep",
            String(repeating: "- ", count: 2_000),
            String(repeating: "  - x\n", count: 500).enumerated().map { index, character in index % 7 == 0 ? "\t" : String(character) }.joined(),
            String(repeating: "|", count: 3_000) + "\n" + String(repeating: "-|", count: 1_500),
            "```", "$$", "\\[", "| a |\n|", "\r\n\r\n\r", "\u{0}\u{FFFD}\u{1F600}",
            String(repeating: "*_~`$[", count: 2_000)
        ]
        for input in inputs {
            _ = parser.parse(input)
        }
    }
}

@Suite("Markdown inline parser")
struct MarkdownInlineParserTests {
    let parser = MarkdownInlineParser()

    @Test("Emphasis, strong, strikethrough, code, and links")
    func formatting() {
        let inlines = parser.parse("A **bold** and *it* ~~gone~~ `x*y` [site](https://example.com).")
        #expect(inlines == [
            .text("A "), .strong([.text("bold")]), .text(" and "), .emphasis([.text("it")]), .text(" "),
            .strikethrough([.text("gone")]), .text(" "), .code("x*y"), .text(" "),
            .link(text: "site", url: "https://example.com"), .text(".")
        ])
    }

    @Test("Inline math with dollars and parentheses")
    func inlineMath() {
        #expect(parser.parse("Area is $\\pi r^2$ here") == [.text("Area is "), .inlineMath("\\pi r^2"), .text(" here")])
        #expect(parser.parse("Also \\( x+1 \\).") == [.text("Also "), .inlineMath("x+1"), .text(".")])
    }

    @Test("Currency is not mistaken for math")
    func currency() {
        #expect(parser.parse("It costs $5 and $10 today") == [.text("It costs $5 and $10 today")])
        #expect(parser.parse("Between $5 and $10") == [.text("Between $5 and $10")])
        #expect(parser.parse("Pay $ 5 or $x$") == [.text("Pay $ 5 or "), .inlineMath("x")])
    }

    @Test("Unmatched delimiters stay literal and snake_case is untouched")
    func unmatched() {
        #expect(parser.parse("2 * 3 = 6 and **open") == [.text("2 * 3 = 6 and **open")])
        #expect(parser.parse("use snake_case_name") == [.text("use snake_case_name")])
        #expect(parser.parse("``unclosed") == [.text("``unclosed")])
    }

    @Test("Plain text strips formatting")
    func plainText() {
        #expect(MarkdownInlineParser.plainText(parser.parse("**Step** [one](u) `x`")) == "Step one x")
    }

    @Test("Hostile delimiter runs finish quickly without crashing")
    func hostile() {
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            _ = parser.parse(String(repeating: "*", count: 20_000))
            _ = parser.parse(String(repeating: "$a ", count: 10_000))
            _ = parser.parse(String(repeating: "[", count: 5_000) + "](")
            _ = parser.parse(String(repeating: "\\", count: 5_001))
        }
        #expect(elapsed < .seconds(5))
    }
}
