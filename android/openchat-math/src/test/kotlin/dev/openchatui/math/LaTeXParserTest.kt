package dev.openchatui.math

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.Arguments
import org.junit.jupiter.params.provider.MethodSource
import org.junit.jupiter.params.provider.ValueSource

@DisplayName("LaTeX parser")
class LaTeXParserTest {
    private fun v(value: String) = MathNode.Variable(value)

    private fun n(value: String) = MathNode.Number(value)

    @Test
    @DisplayName("Fractions parse into numerator and denominator")
    fun fraction() {
        val result = LaTeXParser.parse("""\frac{a}{b}""")
        assertTrue(result.isWellFormed)
        assertEquals(listOf(MathNode.Fraction(listOf(v("a")), listOf(v("b")))), result.nodes)
    }

    @Test
    @DisplayName("Fractions accept single-token arguments without braces")
    fun bracelessFraction() {
        val result = LaTeXParser.parse("""\frac12""")
        assertTrue(result.isWellFormed)
        assertEquals(listOf(MathNode.Fraction(listOf(n("1")), listOf(n("2")))), result.nodes)
    }

    @Test
    @DisplayName("Superscripts and subscripts attach to the preceding atom in either order")
    fun scripts() {
        val result = LaTeXParser.parse("x_i^2")
        assertTrue(result.isWellFormed)
        assertEquals(listOf(MathNode.Scripts(v("x"), listOf(n("2")), listOf(v("i")))), result.nodes)
        assertEquals(result.nodes, LaTeXParser.parse("x^2_i").nodes)
    }

    @Test
    @DisplayName("A bare script takes one digit, not the whole number")
    fun singleDigitScript() {
        assertEquals(listOf(MathNode.Scripts(v("x"), listOf(n("2")), null), n("3")), LaTeXParser.parse("x^23").nodes)
    }

    @Test
    @DisplayName("E = mc^2 keeps the relation and the exponent")
    fun massEnergy() {
        val result = LaTeXParser.parse("E = mc^2")
        assertTrue(result.isWellFormed)
        assertEquals(
            listOf(v("E"), MathNode.Binary("="), v("m"), MathNode.Scripts(v("c"), listOf(n("2")), null)),
            result.nodes,
        )
        assertEquals("E = mc²", MathPlainText.text("E = mc^2"))
    }

    @ParameterizedTest
    @MethodSource("greekCases")
    @DisplayName("Greek letters: lowercase are italic variables, uppercase are upright symbols")
    fun greek(latex: String, expected: MathNode) {
        val result = LaTeXParser.parse(latex)
        assertTrue(result.isWellFormed)
        assertEquals(listOf(expected), result.nodes)
    }

    @Test
    @DisplayName("Big operators keep their limits as scripts")
    fun sumWithLimits() {
        val result = LaTeXParser.parse("""\sum_{i=1}^{n} i = \frac{n(n+1)}{2}""")
        assertTrue(result.isWellFormed)
        val first = result.nodes.first() as MathNode.Scripts
        assertEquals(MathNode.LargeOperator("∑"), first.base)
        assertEquals(listOf(v("n")), first.superscript)
        assertEquals(listOf(v("i"), MathNode.Binary("="), n("1")), first.subscript)
        assertTrue(first.base.takesLimitsInDisplay)
        assertFalse(MathNode.LargeOperator("∫").takesLimitsInDisplay)
        val last = result.nodes.last() as MathNode.Fraction
        assertEquals(
            listOf(v("n"), MathNode.Delimiter("("), v("n"), MathNode.Binary("+"), n("1"), MathNode.Delimiter(")")),
            last.numerator,
        )
    }

    @Test
    @DisplayName("Square roots with and without an index")
    fun roots() {
        assertEquals(listOf(MathNode.Root(listOf(v("x")), null)), LaTeXParser.parse("""\sqrt{x}""").nodes)
        assertEquals(listOf(MathNode.Root(listOf(n("8")), listOf(n("3")))), LaTeXParser.parse("""\sqrt[3]{8}""").nodes)
    }

    @Test
    @DisplayName("Text keeps its spaces and functions stay upright")
    fun textAndFunctions() {
        assertEquals(listOf(MathNode.Text("if "), v("x")), LaTeXParser.parse("""\text{if } x""").nodes)
        assertEquals(listOf(MathNode.Function("sin"), v("x")), LaTeXParser.parse("""\sin x""").nodes)
    }

    @Test
    @DisplayName("Blackboard bold maps letters to double-struck symbols")
    fun blackboardBold() {
        assertEquals(listOf(MathNode.Symbol("ℝ")), LaTeXParser.parse("""\mathbb{R}""").nodes)
    }

    @Test
    @DisplayName("A missing closing brace is reported and the content is kept")
    fun unmatchedOpeningBrace() {
        val result = LaTeXParser.parse("""\frac{a}{b""")
        assertTrue(LaTeXParseIssue.UnmatchedOpeningBrace in result.issues)
        assertEquals(listOf(MathNode.Fraction(listOf(v("a")), listOf(v("b")))), result.nodes)
    }

    @Test
    @DisplayName("An extra closing brace is reported and skipped")
    fun unmatchedClosingBrace() {
        val result = LaTeXParser.parse("a}+b")
        assertEquals(listOf(LaTeXParseIssue.UnmatchedClosingBrace), result.issues)
        assertEquals(listOf(v("a"), MathNode.Binary("+"), v("b")), result.nodes)
    }

    @Test
    @DisplayName("Missing arguments and scripts with nothing to attach to don't throw")
    fun missingArguments() {
        val fraction = LaTeXParser.parse("""\frac{a}""")
        assertTrue(LaTeXParseIssue.MissingArgument("frac") in fraction.issues)
        assertEquals(listOf(MathNode.Fraction(listOf(v("a")), emptyList())), fraction.nodes)

        assertEquals(listOf(MathNode.Scripts(MathNode.Symbol(""), listOf(n("2")), null)), LaTeXParser.parse("^2").nodes)
        assertTrue(LaTeXParseIssue.MissingArgument("^") in LaTeXParser.parse("x^").issues)
    }

    @Test
    @DisplayName("Unknown commands are reported and shown by name")
    fun unknownCommand() {
        val result = LaTeXParser.parse("""\foo x""")
        assertEquals(listOf(LaTeXParseIssue.UnknownCommand("foo")), result.issues)
        assertEquals(MathNode.Function("foo"), result.nodes.first())
    }

    @ParameterizedTest
    @MethodSource("hostileCases")
    @DisplayName("Hostile nesting stops at the depth limit instead of overflowing the stack")
    fun hostileNesting(latex: String) {
        assertFalse(LaTeXParser.parse(latex).isWellFormed)
    }

    @Test
    @DisplayName("Overlong input is truncated and reported")
    fun overlongInput() {
        val result = LaTeXParser.parse("x+".repeat(LaTeXParser.MAXIMUM_LENGTH))
        assertTrue(LaTeXParseIssue.InputTooLong in result.issues)
    }

    @Test
    @DisplayName("Characters outside the Basic Multilingual Plane are kept whole")
    fun surrogatePairs() {
        assertEquals(listOf(MathNode.Symbol("𝔼")), LaTeXParser.parse("""\mathbb{E}""").nodes)
        assertEquals("𝟙", MathPlainText.text("""\mathbb{1}"""))
    }

    @Test
    @DisplayName("Plain text uses Unicode scripts when possible and parentheses otherwise")
    fun plainText() {
        assertEquals("x₁²", MathPlainText.text("x_1^2"))
        assertEquals("(a + b)/2", MathPlainText.text("""\frac{a+b}{2}"""))
        assertEquals("√x", MathPlainText.text("""\sqrt{x}"""))
    }

    @ParameterizedTest
    @MethodSource("spacingCases")
    @DisplayName("Function names get a thin space from neighboring terms but not from an opening parenthesis")
    fun functionSpacing(latex: String, expected: String) {
        assertEquals(expected, MathPlainText.text(latex))
    }

    @Test
    @DisplayName("Only function names get operator padding")
    fun functionPaddingSides() {
        val nodes = LaTeXParser.parse("""n \log(n)""").nodes
        assertEquals(MathSpacing.Padding(false, false), MathSpacing.functionPadding(nodes, 0))
        assertEquals(MathSpacing.Padding(true, false), MathSpacing.functionPadding(nodes, 1))
        assertEquals(MathSpacing.Padding(false, false), MathSpacing.functionPadding(listOf(MathNode.Function("min")), 0))
        assertEquals(MathSpacing.Padding(false, false), MathSpacing.functionPadding(emptyList(), 3))
    }

    @ParameterizedTest
    @ValueSource(strings = ["\\frac{1}{2}", "x^{2}", "\\alpha + \\beta", "\\sqrt[3]{x}"])
    @DisplayName("Inline rendering keeps every visible character of the plain text")
    fun inlineText(latex: String) {
        val plain = MathPlainText.text(latex).filterNot { it.isWhitespace() || it == '/' || it == '(' || it == ')' }
        val inline = MathInlineText.text(latex, 17.0).text
        for (character in plain.filterNot { it in "²³" }) assertTrue(character in inline, "Missing $character in $inline")
    }

    companion object {
        @JvmStatic
        fun greekCases(): List<Arguments> = listOf(
            Arguments.of("""\alpha""", MathNode.Variable("α")),
            Arguments.of("""\omega""", MathNode.Variable("ω")),
            Arguments.of("""\pi""", MathNode.Variable("π")),
            Arguments.of("""\Sigma""", MathNode.Symbol("Σ")),
            Arguments.of("""\Omega""", MathNode.Symbol("Ω")),
        )

        @JvmStatic
        fun hostileCases(): List<String> = listOf("{".repeat(5_000), """\frac""".repeat(900), """\sqrt""".repeat(900), "x^{".repeat(1_500))

        @JvmStatic
        fun spacingCases(): List<Arguments> = listOf(
            Arguments.of("""O(n \log n)""", "O(n log n)"),
            Arguments.of("""\ln x""", "ln x"),
            Arguments.of("""\sin(x) + \cos(x)""", "sin(x) + cos(x)"),
            Arguments.of("""2\tan\theta""", "2 tan θ"),
            Arguments.of("""\log_2 n""", "log₂ n"),
        )
    }
}
