import Foundation
import Testing
@testable import OpenChatMath

@Suite("LaTeX parser")
struct LaTeXParserTests {
    @Test("Fractions parse into numerator and denominator")
    func fraction() {
        let result = LaTeXParser.parse(#"\frac{a}{b}"#)
        #expect(result.isWellFormed)
        #expect(result.nodes == [.fraction(numerator: [.variable("a")], denominator: [.variable("b")])])
    }

    @Test("Fractions accept single-token arguments without braces")
    func bracelessFraction() {
        let result = LaTeXParser.parse(#"\frac12"#)
        #expect(result.isWellFormed)
        #expect(result.nodes == [.fraction(numerator: [.number("1")], denominator: [.number("2")])])
    }

    @Test("Superscripts and subscripts attach to the preceding atom in either order")
    func scripts() {
        let result = LaTeXParser.parse("x_i^2")
        #expect(result.isWellFormed)
        #expect(result.nodes == [.scripts(base: .variable("x"), superscript: [.number("2")], subscript: [.variable("i")])])
        let reversed = LaTeXParser.parse("x^2_i")
        #expect(reversed.nodes == result.nodes)
    }

    @Test("A bare script takes one digit, not the whole number")
    func singleDigitScript() {
        let result = LaTeXParser.parse("x^23")
        #expect(result.nodes == [.scripts(base: .variable("x"), superscript: [.number("2")], subscript: nil), .number("3")])
    }

    @Test("E = mc^2 keeps the relation and the exponent")
    func massEnergy() {
        let result = LaTeXParser.parse("E = mc^2")
        #expect(result.isWellFormed)
        #expect(result.nodes == [
            .variable("E"),
            .binary("="),
            .variable("m"),
            .scripts(base: .variable("c"), superscript: [.number("2")], subscript: nil)
        ])
        #expect(MathPlainText.text(for: "E = mc^2") == "E = mc²")
    }

    @Test("Greek letters: lowercase are italic variables, uppercase are upright symbols", arguments: [
        (#"\alpha"#, MathNode.variable("α")),
        (#"\omega"#, MathNode.variable("ω")),
        (#"\pi"#, MathNode.variable("π")),
        (#"\Sigma"#, MathNode.symbol("Σ")),
        (#"\Omega"#, MathNode.symbol("Ω"))
    ] as [(String, MathNode)])
    func greek(latex: String, expected: MathNode) {
        let result = LaTeXParser.parse(latex)
        #expect(result.isWellFormed)
        #expect(result.nodes == [expected])
    }

    @Test("Big operators keep their limits as scripts")
    func sumWithLimits() {
        let result = LaTeXParser.parse(#"\sum_{i=1}^{n} i = \frac{n(n+1)}{2}"#)
        #expect(result.isWellFormed)
        guard case .scripts(let base, let superscript, let subscriptNodes)? = result.nodes.first else {
            Issue.record("Expected the sum to carry scripts")
            return
        }
        #expect(base == .largeOperator("∑"))
        #expect(superscript == [.variable("n")])
        #expect(subscriptNodes == [.variable("i"), .binary("="), .number("1")])
        #expect(base.takesLimitsInDisplay)
        #expect(!MathNode.largeOperator("∫").takesLimitsInDisplay)
        guard case .fraction(let numerator, _)? = result.nodes.last else {
            Issue.record("Expected the right side to be a fraction")
            return
        }
        #expect(numerator == [.variable("n"), .delimiter("("), .variable("n"), .binary("+"), .number("1"), .delimiter(")")])
    }

    @Test("Square roots with and without an index")
    func roots() {
        #expect(LaTeXParser.parse(#"\sqrt{x}"#).nodes == [.root(radicand: [.variable("x")], index: nil)])
        #expect(LaTeXParser.parse(#"\sqrt[3]{8}"#).nodes == [.root(radicand: [.number("8")], index: [.number("3")])])
    }

    @Test("Text keeps its spaces and functions stay upright")
    func textAndFunctions() {
        #expect(LaTeXParser.parse(#"\text{if } x"#).nodes == [.text("if "), .variable("x")])
        #expect(LaTeXParser.parse(#"\sin x"#).nodes == [.function("sin"), .variable("x")])
    }

    @Test("A missing closing brace is reported and the content is kept")
    func unmatchedOpeningBrace() {
        let result = LaTeXParser.parse(#"\frac{a}{b"#)
        #expect(result.issues.contains(.unmatchedOpeningBrace))
        #expect(result.nodes == [.fraction(numerator: [.variable("a")], denominator: [.variable("b")])])
    }

    @Test("An extra closing brace is reported and skipped")
    func unmatchedClosingBrace() {
        let result = LaTeXParser.parse("a}+b")
        #expect(result.issues == [.unmatchedClosingBrace])
        #expect(result.nodes == [.variable("a"), .binary("+"), .variable("b")])
    }

    @Test("Missing arguments and scripts with nothing to attach to don't trap")
    func missingArguments() {
        let fraction = LaTeXParser.parse(#"\frac{a}"#)
        #expect(fraction.issues.contains(.missingArgument(command: "frac")))
        #expect(fraction.nodes == [.fraction(numerator: [.variable("a")], denominator: [])])

        let script = LaTeXParser.parse("^2")
        #expect(script.nodes == [.scripts(base: .symbol(""), superscript: [.number("2")], subscript: nil)])

        let dangling = LaTeXParser.parse("x^")
        #expect(dangling.issues.contains(.missingArgument(command: "^")))
    }

    @Test("Unknown commands are reported and shown by name")
    func unknownCommand() {
        let result = LaTeXParser.parse(#"\foo x"#)
        #expect(result.issues == [.unknownCommand("foo")])
        #expect(result.nodes.first == .function("foo"))
    }

    @Test("Hostile nesting stops at the depth limit instead of overflowing the stack", arguments: [
        String(repeating: "{", count: 5_000),
        String(repeating: #"\frac"#, count: 900),
        String(repeating: #"\sqrt"#, count: 900),
        String(repeating: "x^{", count: 1_500)
    ])
    func hostileNesting(latex: String) {
        let result = LaTeXParser.parse(latex)
        #expect(!result.isWellFormed)
    }

    @Test("Overlong input is truncated and reported")
    func overlongInput() {
        let result = LaTeXParser.parse(String(repeating: "x+", count: LaTeXParser.maximumLength))
        #expect(result.issues.contains(.inputTooLong))
    }

    @Test("Plain text uses Unicode scripts when possible and parentheses otherwise")
    func plainText() {
        #expect(MathPlainText.text(for: #"x_1^2"#) == "x₁²")
        #expect(MathPlainText.text(for: #"\frac{a+b}{2}"#) == "(a + b)/2")
        #expect(MathPlainText.text(for: #"\sqrt{x}"#) == "√x")
    }

    @Test("Function names get a thin space from neighboring terms but not from an opening parenthesis", arguments: [
        (#"O(n \log n)"#, "O(n log n)"),
        (#"\ln x"#, "ln x"),
        (#"\sin(x) + \cos(x)"#, "sin(x) + cos(x)"),
        (#"2\tan\theta"#, "2 tan θ"),
        (#"\log_2 n"#, "log₂ n")
    ])
    func functionSpacing(latex: String, expected: String) {
        #expect(MathPlainText.text(for: latex) == expected)
    }

    @Test("Only function names get operator padding")
    func functionPaddingSides() {
        let nodes = LaTeXParser.parse(#"n \log(n)"#).nodes
        let variable = MathSpacing.functionPadding(in: nodes, at: 0)
        #expect(!variable.leading && !variable.trailing)
        let function = MathSpacing.functionPadding(in: nodes, at: 1)
        #expect(function.leading && !function.trailing)
        let alone = MathSpacing.functionPadding(in: [.function("min")], at: 0)
        #expect(!alone.leading && !alone.trailing)
        let outOfRange = MathSpacing.functionPadding(in: [], at: 3)
        #expect(!outOfRange.leading && !outOfRange.trailing)
    }
}
