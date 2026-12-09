package dev.openchatui.math

/** One node of a parsed LaTeX math expression. */
public sealed interface MathNode {
    /** An italic identifier, such as `x` or `\alpha`. */
    public data class Variable(val value: String) : MathNode

    public data class Number(val value: String) : MathNode

    /** An upright symbol, such as `\infty`, `\Sigma`, or punctuation. */
    public data class Symbol(val value: String) : MathNode

    /** A binary operator or relation that gets space on both sides, such as `+` or `\leq`. */
    public data class Binary(val value: String) : MathNode

    /** An upright function name, such as `sin` or `log`. */
    public data class Function(val name: String) : MathNode

    public data class Text(val value: String) : MathNode

    /** Horizontal space in ems. */
    public data class Space(val ems: Double) : MathNode

    public data class Delimiter(val value: String) : MathNode

    public data class Group(val nodes: List<MathNode>) : MathNode

    public data class Fraction(val numerator: List<MathNode>, val denominator: List<MathNode>) : MathNode

    public data class Root(val radicand: List<MathNode>, val index: List<MathNode>?) : MathNode

    public data class Scripts(val base: MathNode, val superscript: List<MathNode>?, val subscript: List<MathNode>?) : MathNode

    /** `\sum`, `\prod`, `\int`, and friends. */
    public data class LargeOperator(val symbol: String) : MathNode

    /** An accent such as `\hat` or `\vec` drawn over its content. */
    public data class Accent(val mark: String, val nodes: List<MathNode>) : MathNode

    /** Whether display math places scripts above and below instead of to the right. */
    public val takesLimitsInDisplay: Boolean
        get() = when (this) {
            is LargeOperator -> symbol !in LaTeXParser.integralSymbols
            is Function -> name in LaTeXParser.limitFunctions
            else -> false
        }
}

public sealed interface LaTeXParseIssue {
    public data object UnmatchedOpeningBrace : LaTeXParseIssue

    public data object UnmatchedClosingBrace : LaTeXParseIssue

    public data class MissingArgument(val command: String) : LaTeXParseIssue

    public data class UnknownCommand(val name: String) : LaTeXParseIssue

    public data object NestingTooDeep : LaTeXParseIssue

    public data object InputTooLong : LaTeXParseIssue
}

public data class LaTeXParseResult(
    val nodes: List<MathNode>,
    /** Problems found while parsing. The parser always recovers, so [nodes] is still renderable. */
    val issues: List<LaTeXParseIssue>,
) {
    public val isWellFormed: Boolean
        get() = issues.isEmpty()
}

/**
 * A forgiving parser for the LaTeX math subset chat models write: fractions, scripts, roots,
 * Greek letters, big operators, common symbols, `\text`, and `\left`/`\right` delimiters.
 *
 * It never throws. Malformed input produces a best-effort tree plus `issues`.
 */
public class LaTeXParser private constructor(private val characters: IntArray) {
    private var position = 0
    private var depth = 0
    private val issues = mutableListOf<LaTeXParseIssue>()

    private val isAtEnd: Boolean
        get() = position >= characters.size

    private val current: Int?
        get() = if (isAtEnd) null else characters[position]

    private fun peek(offset: Int = 1): Int? = characters.getOrNull(position + offset)

    private fun skipWhitespace() {
        while (true) {
            val character = current ?: return
            if (!isWhitespace(character)) return
            position += 1
        }
    }

    // Sequences

    /** Parses until [terminator] (consumed) or the end of input. */
    private fun parseSequence(terminator: Int?): List<MathNode> {
        depth += 1
        try {
            if (depth > MAXIMUM_DEPTH) {
                issues.add(LaTeXParseIssue.NestingTooDeep)
                val rest = codePointsToString(characters, position, characters.size)
                position = characters.size
                return if (rest.isEmpty()) emptyList() else listOf(MathNode.Text(rest))
            }
            val nodes = mutableListOf<MathNode>()
            while (true) {
                val character = current ?: break
                if (terminator != null && character == terminator) {
                    position += 1
                    return nodes
                }
                when (character) {
                    '}'.code -> {
                        issues.add(LaTeXParseIssue.UnmatchedClosingBrace)
                        position += 1
                    }
                    '{'.code -> {
                        position += 1
                        nodes.add(MathNode.Group(parseSequence('}'.code)))
                    }
                    '^'.code, '_'.code -> {
                        position += 1
                        val argument = parseArgument(String(Character.toChars(character)))
                        attachScript(argument, character == '^'.code, nodes)
                    }
                    '\\'.code -> {
                        position += 1
                        parseCommand()?.let(nodes::add)
                    }
                    '&'.code -> {
                        position += 1
                        nodes.add(MathNode.Space(1.0))
                    }
                    else -> {
                        if (isWhitespace(character)) {
                            position += 1
                        } else {
                            parseAtom()?.let(nodes::add)
                        }
                    }
                }
            }
            if (terminator == '}'.code) issues.add(LaTeXParseIssue.UnmatchedOpeningBrace)
            return nodes
        } finally {
            depth -= 1
        }
    }

    private fun attachScript(argument: List<MathNode>?, isSuperscript: Boolean, nodes: MutableList<MathNode>) {
        val script = argument ?: emptyList()
        val last = nodes.lastOrNull()
        if (last is MathNode.Scripts) {
            if (isSuperscript && last.superscript == null) {
                nodes[nodes.lastIndex] = last.copy(superscript = script)
                return
            }
            if (!isSuperscript && last.subscript == null) {
                nodes[nodes.lastIndex] = last.copy(subscript = script)
                return
            }
        }
        val base = nodes.removeLastOrNull() ?: MathNode.Symbol("")
        nodes.add(
            MathNode.Scripts(
                base = base,
                superscript = if (isSuperscript) script else null,
                subscript = if (isSuperscript) null else script,
            ),
        )
    }

    /** A `{group}`, a single command, or a single character. `null` when nothing follows. */
    private fun parseArgument(command: String): List<MathNode>? {
        // Commands can nest without braces (`\frac\frac\frac...`), so arguments count toward depth too.
        depth += 1
        try {
            if (depth > MAXIMUM_DEPTH) {
                issues.add(LaTeXParseIssue.NestingTooDeep)
                position = characters.size
                return null
            }
            skipWhitespace()
            val character = current
            if (character == null || character == '}'.code) {
                issues.add(LaTeXParseIssue.MissingArgument(command))
                return null
            }
            if (character == '{'.code) {
                position += 1
                return parseSequence('}'.code)
            }
            if (character == '\\'.code) {
                position += 1
                return parseCommand()?.let { listOf(it) } ?: emptyList()
            }
            if (character == '^'.code || character == '_'.code) {
                issues.add(LaTeXParseIssue.MissingArgument(command))
                return null
            }
            // A single digit, not a whole number: `x^23` is x squared followed by 3.
            position += 1
            if (isNumber(character)) return listOf(MathNode.Number(string(character)))
            return atom(character)?.let { listOf(it) } ?: emptyList()
        } finally {
            depth -= 1
        }
    }

    /** Reads a `{...}` argument as raw text, keeping spaces, for `\text` and friends. */
    private fun parseRawArgument(command: String): String? {
        skipWhitespace()
        if (current != '{'.code) {
            val character = current
            if (character != null && character != '}'.code) {
                position += 1
                return string(character)
            }
            issues.add(LaTeXParseIssue.MissingArgument(command))
            return null
        }
        position += 1
        val text = StringBuilder()
        var level = 1
        while (true) {
            val character = current ?: break
            position += 1
            if (character == '{'.code) level += 1
            if (character == '}'.code) {
                level -= 1
                if (level == 0) return text.toString()
            }
            val next = current
            if (character == '\\'.code && next != null && next in RAW_ESCAPES) {
                text.appendCodePoint(next)
                position += 1
                continue
            }
            text.appendCodePoint(character)
        }
        issues.add(LaTeXParseIssue.UnmatchedOpeningBrace)
        return text.toString()
    }

    // Atoms

    private fun parseAtom(): MathNode? {
        val character = current ?: return null
        if (isNumber(character) || (character == '.'.code && peek()?.let(::isNumber) == true)) {
            val digits = StringBuilder()
            while (true) {
                val next = current ?: break
                if (!(isNumber(next) || (next == '.'.code && peek()?.let(::isNumber) == true))) break
                digits.appendCodePoint(next)
                position += 1
            }
            return MathNode.Number(digits.toString())
        }
        position += 1
        return atom(character)
    }

    private fun atom(character: Int): MathNode? {
        if (Character.isLetter(character)) return MathNode.Variable(string(character))
        if (isNumber(character)) return MathNode.Number(string(character))
        return when (character) {
            '+'.code, '='.code, '<'.code, '>'.code -> MathNode.Binary(string(character))
            '*'.code -> MathNode.Binary("∗")
            '-'.code -> MathNode.Binary("\u2212")
            '('.code, ')'.code, '['.code, ']'.code, '|'.code -> MathNode.Delimiter(string(character))
            '\''.code -> MathNode.Symbol("′")
            '~'.code -> MathNode.Space(0.33)
            else -> MathNode.Symbol(string(character))
        }
    }

    // Commands

    private fun parseCommand(): MathNode? {
        val first = current ?: return MathNode.Symbol("\\")
        if (!Character.isLetter(first)) {
            position += 1
            return when (first) {
                ','.code -> MathNode.Space(0.17)
                ':'.code, '>'.code -> MathNode.Space(0.22)
                ';'.code -> MathNode.Space(0.28)
                '!'.code -> null
                ' '.code -> MathNode.Space(0.33)
                '\\'.code -> MathNode.Space(1.0)
                '{'.code, '}'.code -> MathNode.Delimiter(string(first))
                '|'.code -> MathNode.Delimiter("‖")
                else -> MathNode.Symbol(string(first))
            }
        }
        val name = StringBuilder()
        while (true) {
            val character = current ?: break
            if (!Character.isLetter(character)) break
            name.appendCodePoint(character)
            position += 1
        }
        return node(name.toString())
    }

    private fun node(name: String): MathNode? {
        when (name) {
            "frac", "dfrac", "tfrac", "cfrac" -> {
                val numerator = parseArgument(name) ?: emptyList()
                val denominator = parseArgument(name) ?: emptyList()
                return MathNode.Fraction(numerator, denominator)
            }
            "binom", "dbinom", "tbinom" -> {
                val top = parseArgument(name) ?: emptyList()
                val bottom = parseArgument(name) ?: emptyList()
                return MathNode.Group(listOf(MathNode.Delimiter("("), MathNode.Fraction(top, bottom), MathNode.Delimiter(")")))
            }
            "sqrt" -> {
                skipWhitespace()
                var index: List<MathNode>? = null
                if (current == '['.code) {
                    position += 1
                    index = parseSequence(']'.code)
                }
                return MathNode.Root(parseArgument(name) ?: emptyList(), index)
            }
            "text", "textrm", "textit", "textbf", "mbox", "textnormal" -> return parseRawArgument(name)?.let { MathNode.Text(it) }
            "mathrm", "operatorname", "mathsf", "mathtt" -> return parseRawArgument(name)?.let { MathNode.Function(it) }
            "mathbf", "boldsymbol", "mathit", "bm", "mathcal", "mathscr", "mathfrak" ->
                return MathNode.Group(parseArgument(name) ?: emptyList())
            "mathbb" -> {
                val raw = parseRawArgument(name) ?: return null
                val mapped = StringBuilder()
                raw.codePoints().forEach { mapped.append(doubleStruck[it] ?: string(it)) }
                return MathNode.Symbol(mapped.toString())
            }
            "left", "right", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "big", "Big", "bigg", "Bigg", "middle" ->
                return parseDelimiterAfterSizing()
            "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "nonumber", "notag" -> return null
            "quad" -> return MathNode.Space(1.0)
            "qquad" -> return MathNode.Space(2.0)
            "hat", "widehat", "bar", "overline", "vec", "dot", "ddot", "tilde", "widetilde", "check", "breve", "acute", "grave" ->
                return MathNode.Accent(accents[name] ?: "\u0302", parseArgument(name) ?: emptyList())
        }
        greekLowercase[name]?.let { return MathNode.Variable(it) }
        greekUppercase[name]?.let { return MathNode.Symbol(it) }
        largeOperators[name]?.let { return MathNode.LargeOperator(it) }
        if (name in functionNames) return MathNode.Function(name)
        binaryOperators[name]?.let { return MathNode.Binary(it) }
        delimiters[name]?.let { return MathNode.Delimiter(it) }
        symbols[name]?.let { return MathNode.Symbol(it) }
        issues.add(LaTeXParseIssue.UnknownCommand(name))
        return MathNode.Function(name)
    }

    /** After `\left`, `\right`, or a `\big` size command, reads the delimiter that follows. */
    private fun parseDelimiterAfterSizing(): MathNode? {
        skipWhitespace()
        val character = current ?: return null
        if (character == '.'.code) {
            position += 1
            return null
        }
        if (character == '\\'.code) {
            position += 1
            return parseCommand()
        }
        if (character in SIZED_DELIMITERS) {
            position += 1
            return when (character) {
                '<'.code -> MathNode.Delimiter("⟨")
                '>'.code -> MathNode.Delimiter("⟩")
                else -> MathNode.Delimiter(string(character))
            }
        }
        return null
    }

    public companion object {
        public const val MAXIMUM_LENGTH: Int = 4_000
        public const val MAXIMUM_DEPTH: Int = 48

        public fun parse(latex: String): LaTeXParseResult {
            var points = latex.codePoints().toArray()
            val initialIssues = mutableListOf<LaTeXParseIssue>()
            if (points.size > MAXIMUM_LENGTH) {
                points = points.copyOf(MAXIMUM_LENGTH)
                initialIssues.add(LaTeXParseIssue.InputTooLong)
            }
            val parser = LaTeXParser(points)
            parser.issues.addAll(initialIssues)
            val nodes = parser.parseSequence(null)
            return LaTeXParseResult(nodes, parser.issues.toList())
        }

        private val RAW_ESCAPES: Set<Int> = "{}_%$&# ".codePoints().toArray().toSet()
        private val SIZED_DELIMITERS: Set<Int> = "()[]|/<>".codePoints().toArray().toSet()

        internal fun string(codePoint: Int): String = String(Character.toChars(codePoint))

        private fun codePointsToString(points: IntArray, from: Int, to: Int): String {
            val builder = StringBuilder()
            for (index in from until to) builder.appendCodePoint(points[index])
            return builder.toString()
        }

        private fun isWhitespace(codePoint: Int): Boolean = Character.isWhitespace(codePoint) || Character.isSpaceChar(codePoint)

        /** Decimal digits plus other numeric characters, like Swift's `Character.isNumber`. */
        internal fun isNumber(codePoint: Int): Boolean = when (Character.getType(codePoint)) {
            Character.DECIMAL_DIGIT_NUMBER.toInt(), Character.LETTER_NUMBER.toInt(), Character.OTHER_NUMBER.toInt() -> true
            else -> false
        }

        internal val integralSymbols: Set<String> = setOf("∫", "∬", "∭", "∮")
        internal val limitFunctions: Set<String> =
            setOf("lim", "max", "min", "sup", "inf", "limsup", "liminf", "det", "gcd", "Pr", "argmax", "argmin")

        internal val greekLowercase: Map<String, String> = mapOf(
            "alpha" to "α", "beta" to "β", "gamma" to "γ", "delta" to "δ", "epsilon" to "ϵ", "varepsilon" to "ε",
            "zeta" to "ζ", "eta" to "η", "theta" to "θ", "vartheta" to "ϑ", "iota" to "ι", "kappa" to "κ",
            "lambda" to "λ", "mu" to "μ", "nu" to "ν", "xi" to "ξ", "omicron" to "ο", "pi" to "π", "varpi" to "ϖ",
            "rho" to "ρ", "varrho" to "ϱ", "sigma" to "σ", "varsigma" to "ς", "tau" to "τ", "upsilon" to "υ",
            "phi" to "ϕ", "varphi" to "φ", "chi" to "χ", "psi" to "ψ", "omega" to "ω",
        )

        internal val greekUppercase: Map<String, String> = mapOf(
            "Gamma" to "Γ", "Delta" to "Δ", "Theta" to "Θ", "Lambda" to "Λ", "Xi" to "Ξ", "Pi" to "Π",
            "Sigma" to "Σ", "Upsilon" to "Υ", "Phi" to "Φ", "Psi" to "Ψ", "Omega" to "Ω",
        )

        internal val largeOperators: Map<String, String> = mapOf(
            "sum" to "∑", "prod" to "∏", "coprod" to "∐", "int" to "∫", "iint" to "∬", "iiint" to "∭", "oint" to "∮",
            "bigcup" to "⋃", "bigcap" to "⋂", "bigoplus" to "⨁", "bigotimes" to "⨂",
        )

        internal val functionNames: Set<String> = setOf(
            "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
            "log", "ln", "lg", "exp", "lim", "limsup", "liminf", "max", "min", "sup", "inf", "det", "dim",
            "ker", "deg", "gcd", "hom", "arg", "Pr", "mod", "bmod", "argmax", "argmin",
        )

        internal val binaryOperators: Map<String, String> = mapOf(
            "cdot" to "⋅", "times" to "×", "div" to "÷", "pm" to "±", "mp" to "∓", "ast" to "∗", "star" to "⋆", "circ" to "∘",
            "leq" to "≤", "le" to "≤", "geq" to "≥", "ge" to "≥", "neq" to "≠", "ne" to "≠", "approx" to "≈", "equiv" to "≡",
            "sim" to "∼", "simeq" to "≃", "cong" to "≅", "propto" to "∝", "ll" to "≪", "gg" to "≫",
            "to" to "→", "rightarrow" to "→", "leftarrow" to "←", "gets" to "←", "Rightarrow" to "⇒", "Leftarrow" to "⇐",
            "leftrightarrow" to "↔", "Leftrightarrow" to "⇔", "iff" to "⟺", "implies" to "⟹", "mapsto" to "↦",
            "in" to "∈", "notin" to "∉", "ni" to "∋", "subset" to "⊂", "subseteq" to "⊆", "supset" to "⊃", "supseteq" to "⊇",
            "cup" to "∪", "cap" to "∩", "setminus" to "∖", "wedge" to "∧", "land" to "∧", "vee" to "∨", "lor" to "∨",
            "oplus" to "⊕", "otimes" to "⊗", "perp" to "⊥", "parallel" to "∥", "mid" to "∣",
        )

        internal val delimiters: Map<String, String> = mapOf(
            "langle" to "⟨", "rangle" to "⟩", "lfloor" to "⌊", "rfloor" to "⌋", "lceil" to "⌈", "rceil" to "⌉",
            "vert" to "|", "lvert" to "|", "rvert" to "|", "Vert" to "‖", "lVert" to "‖", "rVert" to "‖",
            "lbrace" to "{", "rbrace" to "}",
        )

        internal val symbols: Map<String, String> = mapOf(
            "infty" to "∞", "partial" to "∂", "nabla" to "∇", "forall" to "∀", "exists" to "∃", "nexists" to "∄",
            "emptyset" to "∅", "varnothing" to "∅", "neg" to "¬", "lnot" to "¬", "ldots" to "…", "dots" to "…",
            "cdots" to "⋯", "vdots" to "⋮", "ddots" to "⋱", "angle" to "∠", "triangle" to "△", "prime" to "′",
            "degree" to "°", "hbar" to "ℏ", "ell" to "ℓ", "Re" to "ℜ", "Im" to "ℑ", "aleph" to "ℵ", "wp" to "℘",
            "therefore" to "∴", "because" to "∵", "checkmark" to "✓", "dagger" to "†", "S" to "§", "P" to "¶",
            "percent" to "%", "colon" to ":",
        )

        internal val doubleStruck: Map<Int, String> = mapOf(
            'R'.code to "ℝ", 'N'.code to "ℕ", 'Z'.code to "ℤ", 'Q'.code to "ℚ", 'C'.code to "ℂ", 'P'.code to "ℙ",
            'H'.code to "ℍ", 'E'.code to "𝔼", '1'.code to "𝟙",
        )

        internal val accents: Map<String, String> = mapOf(
            "hat" to "\u0302", "widehat" to "\u0302", "bar" to "\u0305", "overline" to "\u0305", "vec" to "\u20D7",
            "dot" to "\u0307", "ddot" to "\u0308", "tilde" to "\u0303", "widetilde" to "\u0303", "check" to "\u030C",
            "breve" to "\u0306", "acute" to "\u0301", "grave" to "\u0300",
        )
    }
}

/**
 * Thin spaces around upright function names such as `\log` and `\sin`, following TeX's operator
 * spacing: `n \log n` reads "n log n", while `\sin(x)` and `-\log x` stay tight on the left or right.
 */
internal object MathSpacing {
    private enum class Kind { Ordinary, Function, Opening, Closing, Other }

    private fun kind(node: MathNode): Kind = when (node) {
        is MathNode.Function -> Kind.Function
        is MathNode.Scripts -> if (kind(node.base) == Kind.Function) Kind.Function else Kind.Ordinary
        is MathNode.Variable, is MathNode.Number, is MathNode.Symbol, is MathNode.Text, is MathNode.Group,
        is MathNode.Fraction, is MathNode.Root, is MathNode.Accent, is MathNode.LargeOperator,
        -> Kind.Ordinary
        is MathNode.Delimiter -> when (node.value) {
            "(", "[", "{", "⟨", "⌊", "⌈" -> Kind.Opening
            "|", "‖" -> Kind.Ordinary
            else -> Kind.Closing
        }
        is MathNode.Binary, is MathNode.Space -> Kind.Other
    }

    data class Padding(val leading: Boolean, val trailing: Boolean)

    /** Whether `nodes[index]` is a function name that needs a thin space before and after it. */
    fun functionPadding(nodes: List<MathNode>, index: Int): Padding {
        if (index !in nodes.indices || kind(nodes[index]) != Kind.Function) return Padding(false, false)
        val previous = if (index > 0) kind(nodes[index - 1]) else Kind.Other
        val next = if (index + 1 < nodes.size) kind(nodes[index + 1]) else Kind.Other
        val leading = previous == Kind.Ordinary || previous == Kind.Closing
        val trailing = next == Kind.Ordinary || next == Kind.Function
        return Padding(leading, trailing)
    }
}

/** Linear text for math, used for accessibility labels and copy. */
public object MathPlainText {
    public fun text(latex: String): String = text(LaTeXParser.parse(latex).nodes)

    public fun text(nodes: List<MathNode>): String {
        val output = StringBuilder()
        nodes.forEachIndexed { index, node ->
            val padding = MathSpacing.functionPadding(nodes, index)
            if (padding.leading && output.lastOrNull() != ' ') output.append(' ')
            output.append(text(node))
            if (padding.trailing) output.append(' ')
        }
        return output.toString().trim(' ', '\t')
    }

    internal fun text(node: MathNode): String = when (node) {
        is MathNode.Variable -> node.value
        is MathNode.Number -> node.value
        is MathNode.Symbol -> node.value
        is MathNode.Delimiter -> node.value
        is MathNode.Binary -> " ${node.value} "
        is MathNode.Function -> node.name
        is MathNode.Text -> node.value
        is MathNode.Space -> if (node.ems > 0.5) "  " else " "
        is MathNode.Group -> text(node.nodes)
        is MathNode.Fraction -> "${wrapped(node.numerator)}/${wrapped(node.denominator)}"
        is MathNode.Root -> "${node.index?.let { text(it) } ?: ""}√${wrapped(node.radicand)}"
        is MathNode.Scripts -> {
            val result = StringBuilder(text(node.base))
            node.subscript?.let { result.append(scripted(it, subscriptCharacters, "_")) }
            node.superscript?.let { result.append(scripted(it, superscriptCharacters, "^")) }
            result.toString()
        }
        is MathNode.LargeOperator -> node.symbol
        is MathNode.Accent -> {
            val inner = text(node.nodes)
            if (inner.codePointCount(0, inner.length) == 1) inner + node.mark else inner
        }
    }

    private fun wrapped(nodes: List<MathNode>): String {
        val inner = text(nodes)
        val single = nodes.singleOrNull()
        val isSimple = single is MathNode.Variable || single is MathNode.Number || single is MathNode.Symbol
        return if (isSimple) inner else "($inner)"
    }

    private fun scripted(nodes: List<MathNode>, map: Map<Int, String>, marker: String): String {
        val inner = text(nodes)
        val points = inner.codePoints().toArray()
        val mapped = points.toList().mapNotNull { map[it] }
        if (points.isNotEmpty() && mapped.size == points.size) return mapped.joinToString("")
        return if (points.size == 1) "$marker$inner" else "$marker($inner)"
    }

    private fun table(pairs: String, values: String): Map<Int, String> {
        val keys = pairs.codePoints().toArray()
        val mapped = values.codePoints().toArray()
        return keys.indices.associate { keys[it] to LaTeXParser.string(mapped[it]) }
    }

    internal val superscriptCharacters: Map<Int, String> = table("0123456789+\u2212=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ")
    internal val subscriptCharacters: Map<Int, String> = table("0123456789+\u2212=()aeijnx", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑᵢⱼₙₓ")
}
