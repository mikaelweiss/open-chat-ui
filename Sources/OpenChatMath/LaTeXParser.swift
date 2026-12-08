import Foundation

/// One node of a parsed LaTeX math expression.
public indirect enum MathNode: Sendable, Hashable {
    /// An italic identifier, such as `x` or `\alpha`.
    case variable(String)
    case number(String)
    /// An upright symbol, such as `\infty`, `\Sigma`, or punctuation.
    case symbol(String)
    /// A binary operator or relation that gets space on both sides, such as `+` or `\leq`.
    case binary(String)
    /// An upright function name, such as `sin` or `log`.
    case function(String)
    case text(String)
    /// Horizontal space in ems.
    case space(Double)
    case delimiter(String)
    case group([MathNode])
    case fraction(numerator: [MathNode], denominator: [MathNode])
    case root(radicand: [MathNode], index: [MathNode]?)
    case scripts(base: MathNode, superscript: [MathNode]?, subscript: [MathNode]?)
    /// `\sum`, `\prod`, `\int`, and friends.
    case largeOperator(String)
    /// An accent such as `\hat` or `\vec` drawn over its content.
    case accent(String, [MathNode])

    /// Whether display math places scripts above and below instead of to the right.
    var takesLimitsInDisplay: Bool {
        switch self {
        case .largeOperator(let symbol): return !LaTeXParser.integralSymbols.contains(symbol)
        case .function(let name): return LaTeXParser.limitFunctions.contains(name)
        default: return false
        }
    }
}

public enum LaTeXParseIssue: Sendable, Hashable {
    case unmatchedOpeningBrace
    case unmatchedClosingBrace
    case missingArgument(command: String)
    case unknownCommand(String)
    case nestingTooDeep
    case inputTooLong
}

public struct LaTeXParseResult: Sendable, Hashable {
    public var nodes: [MathNode]
    /// Problems found while parsing. The parser always recovers, so `nodes` is still renderable.
    public var issues: [LaTeXParseIssue]

    public var isWellFormed: Bool { issues.isEmpty }
}

/// A forgiving parser for the LaTeX math subset chat models write: fractions, scripts, roots,
/// Greek letters, big operators, common symbols, `\text`, and `\left`/`\right` delimiters.
///
/// It never throws or traps. Malformed input produces a best-effort tree plus `issues`.
public struct LaTeXParser {
    public static let maximumLength = 4_000
    public static let maximumDepth = 48

    private var characters: [Character]
    private var position = 0
    private var depth = 0
    private var issues: [LaTeXParseIssue] = []

    public static func parse(_ latex: String) -> LaTeXParseResult {
        var source = latex
        var issues: [LaTeXParseIssue] = []
        if source.count > maximumLength {
            source = String(source.prefix(maximumLength))
            issues.append(.inputTooLong)
        }
        var parser = LaTeXParser(characters: Array(source))
        parser.issues = issues
        let nodes = parser.parseSequence(terminator: nil)
        return LaTeXParseResult(nodes: nodes, issues: parser.issues)
    }

    private init(characters: [Character]) {
        self.characters = characters
    }

    // MARK: Sequences

    private var isAtEnd: Bool { position >= characters.count }
    private var current: Character? { isAtEnd ? nil : characters[position] }

    private func peek(_ offset: Int = 1) -> Character? {
        let index = position + offset
        return index < characters.count ? characters[index] : nil
    }

    private mutating func skipWhitespace() {
        while let character = current, character.isWhitespace { position += 1 }
    }

    /// Parses until `terminator` (consumed) or the end of input.
    private mutating func parseSequence(terminator: Character?) -> [MathNode] {
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maximumDepth {
            issues.append(.nestingTooDeep)
            let rest = String(characters[position...])
            position = characters.count
            return rest.isEmpty ? [] : [.text(rest)]
        }

        var nodes: [MathNode] = []
        while let character = current {
            if let terminator, character == terminator {
                position += 1
                return nodes
            }
            switch character {
            case "}":
                issues.append(.unmatchedClosingBrace)
                position += 1
            case "{":
                position += 1
                nodes.append(.group(parseSequence(terminator: "}")))
            case "^", "_":
                position += 1
                let argument = parseArgument(command: String(character))
                attachScript(argument, isSuperscript: character == "^", to: &nodes)
            case "\\":
                position += 1
                if let node = parseCommand() {
                    nodes.append(node)
                }
            case "&":
                position += 1
                nodes.append(.space(1))
            default:
                if character.isWhitespace {
                    position += 1
                } else if let node = parseAtom() {
                    nodes.append(node)
                }
            }
        }
        if terminator == "}" {
            issues.append(.unmatchedOpeningBrace)
        }
        return nodes
    }

    private mutating func attachScript(_ argument: [MathNode]?, isSuperscript: Bool, to nodes: inout [MathNode]) {
        let script = argument ?? []
        if case .scripts(let base, let superscript, let subscriptNodes)? = nodes.last {
            if isSuperscript, superscript == nil {
                nodes[nodes.count - 1] = .scripts(base: base, superscript: script, subscript: subscriptNodes)
                return
            }
            if !isSuperscript, subscriptNodes == nil {
                nodes[nodes.count - 1] = .scripts(base: base, superscript: superscript, subscript: script)
                return
            }
        }
        let base = nodes.popLast() ?? .symbol("")
        nodes.append(.scripts(base: base, superscript: isSuperscript ? script : nil, subscript: isSuperscript ? nil : script))
    }

    /// A `{group}`, a single command, or a single character. `nil` when nothing follows.
    private mutating func parseArgument(command: String) -> [MathNode]? {
        // Commands can nest without braces (`\frac\frac\frac...`), so arguments count toward depth too.
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maximumDepth {
            issues.append(.nestingTooDeep)
            position = characters.count
            return nil
        }
        skipWhitespace()
        guard let character = current, character != "}" else {
            issues.append(.missingArgument(command: command))
            return nil
        }
        if character == "{" {
            position += 1
            return parseSequence(terminator: "}")
        }
        if character == "\\" {
            position += 1
            return parseCommand().map { [$0] } ?? []
        }
        if character == "^" || character == "_" {
            issues.append(.missingArgument(command: command))
            return nil
        }
        // A single digit, not a whole number: `x^23` is x squared followed by 3.
        position += 1
        if character.isNumber { return [.number(String(character))] }
        return parseAtom(character).map { [$0] } ?? []
    }

    /// Reads a `{...}` argument as raw text, keeping spaces, for `\text` and friends.
    private mutating func parseRawArgument(command: String) -> String? {
        skipWhitespace()
        guard current == "{" else {
            if let character = current, character != "}" {
                position += 1
                return String(character)
            }
            issues.append(.missingArgument(command: command))
            return nil
        }
        position += 1
        var text = ""
        var level = 1
        while let character = current {
            position += 1
            if character == "{" { level += 1 }
            if character == "}" {
                level -= 1
                if level == 0 { return text }
            }
            if character == "\\", let next = current, "{}_%$&# ".contains(next) {
                text.append(next)
                position += 1
                continue
            }
            text.append(character)
        }
        issues.append(.unmatchedOpeningBrace)
        return text
    }

    // MARK: Atoms

    private mutating func parseAtom() -> MathNode? {
        guard let character = current else { return nil }
        if character.isNumber || (character == "." && peek()?.isNumber == true) {
            var digits = ""
            while let next = current, next.isNumber || (next == "." && peek()?.isNumber == true) {
                digits.append(next)
                position += 1
            }
            return .number(digits)
        }
        position += 1
        return parseAtom(character)
    }

    private func parseAtom(_ character: Character) -> MathNode? {
        if character.isLetter { return .variable(String(character)) }
        if character.isNumber { return .number(String(character)) }
        switch character {
        case "+", "=", "<", ">", "*": return .binary(character == "*" ? "∗" : String(character))
        case "-": return .binary("\u{2212}")
        case "(", ")", "[", "]", "|": return .delimiter(String(character))
        case "'": return .symbol("′")
        case "~": return .space(0.33)
        default: return .symbol(String(character))
        }
    }

    // MARK: Commands

    private mutating func parseCommand() -> MathNode? {
        guard let first = current else {
            return .symbol("\\")
        }
        guard first.isLetter else {
            position += 1
            switch first {
            case ",": return .space(0.17)
            case ":", ">": return .space(0.22)
            case ";": return .space(0.28)
            case "!": return nil
            case " ": return .space(0.33)
            case "\\": return .space(1)
            case "{", "}": return .delimiter(String(first))
            case "|": return .delimiter("‖")
            default: return .symbol(String(first))
            }
        }
        var name = ""
        while let character = current, character.isLetter {
            name.append(character)
            position += 1
        }
        return node(forCommand: name)
    }

    private mutating func node(forCommand name: String) -> MathNode? {
        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let numerator = parseArgument(command: name) ?? []
            let denominator = parseArgument(command: name) ?? []
            return .fraction(numerator: numerator, denominator: denominator)
        case "binom", "dbinom", "tbinom":
            let top = parseArgument(command: name) ?? []
            let bottom = parseArgument(command: name) ?? []
            return .group([.delimiter("("), .fraction(numerator: top, denominator: bottom), .delimiter(")")])
        case "sqrt":
            skipWhitespace()
            var index: [MathNode]?
            if current == "[" {
                position += 1
                index = parseSequence(terminator: "]")
            }
            return .root(radicand: parseArgument(command: name) ?? [], index: index)
        case "text", "textrm", "textit", "textbf", "mbox", "textnormal":
            return parseRawArgument(command: name).map(MathNode.text)
        case "mathrm", "operatorname", "mathsf", "mathtt":
            return parseRawArgument(command: name).map(MathNode.function)
        case "mathbf", "boldsymbol", "mathit", "bm", "mathcal", "mathscr", "mathfrak":
            return .group(parseArgument(command: name) ?? [])
        case "mathbb":
            guard let raw = parseRawArgument(command: name) else { return nil }
            return .symbol(String(raw.map { Self.doubleStruck[$0] ?? $0 }))
        case "left", "right", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "big", "Big", "bigg", "Bigg", "middle":
            return parseDelimiterAfterSizing()
        case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "nonumber", "notag":
            return nil
        case "quad": return .space(1)
        case "qquad": return .space(2)
        case "hat", "widehat", "bar", "overline", "vec", "dot", "ddot", "tilde", "widetilde", "check", "breve", "acute", "grave":
            return .accent(Self.accents[name] ?? "\u{0302}", parseArgument(command: name) ?? [])
        default:
            break
        }
        if let letter = Self.greekLowercase[name] { return .variable(letter) }
        if let letter = Self.greekUppercase[name] { return .symbol(letter) }
        if let symbol = Self.largeOperators[name] { return .largeOperator(symbol) }
        if Self.functionNames.contains(name) { return .function(name) }
        if let symbol = Self.binaryOperators[name] { return .binary(symbol) }
        if let symbol = Self.delimiters[name] { return .delimiter(symbol) }
        if let symbol = Self.symbols[name] { return .symbol(symbol) }
        issues.append(.unknownCommand(name))
        return .function(name)
    }

    /// After `\left`, `\right`, or a `\big` size command, reads the delimiter that follows.
    private mutating func parseDelimiterAfterSizing() -> MathNode? {
        skipWhitespace()
        guard let character = current else { return nil }
        if character == "." {
            position += 1
            return nil
        }
        if character == "\\" {
            position += 1
            return parseCommand()
        }
        if "()[]|/<>".contains(character) {
            position += 1
            switch character {
            case "<": return .delimiter("⟨")
            case ">": return .delimiter("⟩")
            default: return .delimiter(String(character))
            }
        }
        return nil
    }

    // MARK: Tables

    static let integralSymbols: Set<String> = ["∫", "∬", "∭", "∮"]
    static let limitFunctions: Set<String> = ["lim", "max", "min", "sup", "inf", "limsup", "liminf", "det", "gcd", "Pr", "argmax", "argmin"]

    static let greekLowercase: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π", "varpi": "ϖ",
        "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω"
    ]

    static let greekUppercase: [String: String] = [
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
        "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω"
    ]

    static let largeOperators: [String: String] = [
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂"
    ]

    static let functionNames: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "lg", "exp", "lim", "limsup", "liminf", "max", "min", "sup", "inf", "det", "dim",
        "ker", "deg", "gcd", "hom", "arg", "Pr", "mod", "bmod", "argmax", "argmin"
    ]

    static let binaryOperators: [String: String] = [
        "cdot": "⋅", "times": "×", "div": "÷", "pm": "±", "mp": "∓", "ast": "∗", "star": "⋆", "circ": "∘",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠", "approx": "≈", "equiv": "≡",
        "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←", "Rightarrow": "⇒", "Leftarrow": "⇐",
        "leftrightarrow": "↔", "Leftrightarrow": "⇔", "iff": "⟺", "implies": "⟹", "mapsto": "↦",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇",
        "cup": "∪", "cap": "∩", "setminus": "∖", "wedge": "∧", "land": "∧", "vee": "∨", "lor": "∨",
        "oplus": "⊕", "otimes": "⊗", "perp": "⊥", "parallel": "∥", "mid": "∣"
    ]

    static let delimiters: [String: String] = [
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉",
        "vert": "|", "lvert": "|", "rvert": "|", "Vert": "‖", "lVert": "‖", "rVert": "‖",
        "lbrace": "{", "rbrace": "}"
    ]

    static let symbols: [String: String] = [
        "infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "nexists": "∄",
        "emptyset": "∅", "varnothing": "∅", "neg": "¬", "lnot": "¬", "ldots": "…", "dots": "…",
        "cdots": "⋯", "vdots": "⋮", "ddots": "⋱", "angle": "∠", "triangle": "△", "prime": "′",
        "degree": "°", "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘",
        "therefore": "∴", "because": "∵", "checkmark": "✓", "dagger": "†", "S": "§", "P": "¶",
        "percent": "%", "colon": ":"
    ]

    static let doubleStruck: [Character: Character] = [
        "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "P": "ℙ", "H": "ℍ", "E": "𝔼", "1": "𝟙"
    ]

    static let accents: [String: String] = [
        "hat": "\u{0302}", "widehat": "\u{0302}", "bar": "\u{0305}", "overline": "\u{0305}", "vec": "\u{20D7}",
        "dot": "\u{0307}", "ddot": "\u{0308}", "tilde": "\u{0303}", "widetilde": "\u{0303}", "check": "\u{030C}",
        "breve": "\u{0306}", "acute": "\u{0301}", "grave": "\u{0300}"
    ]
}

/// Thin spaces around upright function names such as `\log` and `\sin`, following TeX's operator
/// spacing: `n \log n` reads "n log n", while `\sin(x)` and `-\log x` stay tight on the left or right.
enum MathSpacing {
    private enum Kind {
        case ordinary, function, opening, closing, other
    }

    private static func kind(of node: MathNode) -> Kind {
        switch node {
        case .function: return .function
        case .scripts(let base, _, _): return kind(of: base) == .function ? .function : .ordinary
        case .variable, .number, .symbol, .text, .group, .fraction, .root, .accent, .largeOperator: return .ordinary
        case .delimiter(let value): return ["(", "[", "{", "⟨", "⌊", "⌈"].contains(value) ? .opening : (["|", "‖"].contains(value) ? .ordinary : .closing)
        case .binary, .space: return .other
        }
    }

    /// Whether `nodes[index]` is a function name that needs a thin space before and after it.
    static func functionPadding(in nodes: [MathNode], at index: Int) -> (leading: Bool, trailing: Bool) {
        guard nodes.indices.contains(index), kind(of: nodes[index]) == .function else { return (false, false) }
        let previous = index > nodes.startIndex ? kind(of: nodes[index - 1]) : .other
        let next = index + 1 < nodes.endIndex ? kind(of: nodes[index + 1]) : .other
        let leading = previous == .ordinary || previous == .closing
        let trailing = next == .ordinary || next == .function
        return (leading, trailing)
    }
}

/// Linear text for math, used for accessibility labels and copy.
public enum MathPlainText {
    public static func text(for latex: String) -> String {
        text(for: LaTeXParser.parse(latex).nodes)
    }

    public static func text(for nodes: [MathNode]) -> String {
        var output = ""
        for (index, node) in nodes.enumerated() {
            let padding = MathSpacing.functionPadding(in: nodes, at: index)
            if padding.leading, output.last != " " { output += " " }
            output += text(for: node)
            if padding.trailing { output += " " }
        }
        return output.trimmingCharacters(in: .whitespaces)
    }

    static func text(for node: MathNode) -> String {
        switch node {
        case .variable(let value), .number(let value), .symbol(let value), .delimiter(let value):
            return value
        case .binary(let value):
            return " \(value) "
        case .function(let name):
            return name
        case .text(let value):
            return value
        case .space(let ems):
            return ems > 0.5 ? "  " : " "
        case .group(let nodes):
            return text(for: nodes)
        case .fraction(let numerator, let denominator):
            return "\(wrapped(numerator))/\(wrapped(denominator))"
        case .root(let radicand, let index):
            let prefix = index.map { "\(text(for: $0))" } ?? ""
            return "\(prefix)√\(wrapped(radicand))"
        case .scripts(let base, let superscript, let subscriptNodes):
            var result = text(for: base)
            if let subscriptNodes { result += scripted(subscriptNodes, map: subscriptCharacters, marker: "_") }
            if let superscript { result += scripted(superscript, map: superscriptCharacters, marker: "^") }
            return result
        case .largeOperator(let symbol):
            return symbol
        case .accent(let mark, let nodes):
            let inner = text(for: nodes)
            return inner.count == 1 ? inner + mark : inner
        }
    }

    private static func wrapped(_ nodes: [MathNode]) -> String {
        let inner = text(for: nodes)
        let isSimple = nodes.count == 1 && {
            switch nodes[0] {
            case .variable, .number, .symbol: return true
            default: return false
            }
        }()
        return isSimple ? inner : "(\(inner))"
    }

    private static func scripted(_ nodes: [MathNode], map: [Character: Character], marker: String) -> String {
        let inner = text(for: nodes)
        let mapped = inner.compactMap { map[$0] }
        if !inner.isEmpty, mapped.count == inner.count {
            return String(mapped)
        }
        return inner.count == 1 ? "\(marker)\(inner)" : "\(marker)(\(inner))"
    }

    static let superscriptCharacters: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ"
    ]

    static let subscriptCharacters: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "−": "₋", "=": "₌", "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "n": "ₙ", "x": "ₓ"
    ]
}
