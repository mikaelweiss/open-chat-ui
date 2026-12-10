import Foundation

/// Content Security Policy for sandboxed widget and artifact HTML.
///
/// The strict default allows only inline styles, inline scripts, and `data:` images:
/// `default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;`
///
/// Hosts can allow specific HTTPS domains per directive. Every domain is normalized and validated,
/// so a value such as `example.com; script-src *` is dropped instead of changing the policy.
public struct SandboxCSPPolicy: Sendable, Hashable {
    /// Domains images may load from, for example `images.example.com` or `*.example.com`.
    public var imageDomains: [String]
    /// Domains stylesheets may load from.
    public var styleDomains: [String]
    /// Domains web fonts may load from. Adds a `font-src` directive when not empty.
    public var fontDomains: [String]
    /// Domains `fetch` and `XMLHttpRequest` may reach. Adds a `connect-src` directive when not empty.
    public var connectDomains: [String]

    public init(imageDomains: [String] = [], styleDomains: [String] = [], fontDomains: [String] = [], connectDomains: [String] = []) {
        self.imageDomains = imageDomains
        self.styleDomains = styleDomains
        self.fontDomains = fontDomains
        self.connectDomains = connectDomains
    }

    /// No network access at all.
    public static let strict = SandboxCSPPolicy()

    /// The policy text, suitable for a `Content-Security-Policy` header or meta tag.
    public var headerValue: String {
        var directives = ["default-src 'none'"]
        directives.append((["style-src", "'unsafe-inline'"] + Self.sources(for: styleDomains)).joined(separator: " "))
        directives.append("script-src 'unsafe-inline'")
        directives.append((["img-src", "data:"] + Self.sources(for: imageDomains)).joined(separator: " "))
        let fonts = Self.sources(for: fontDomains)
        if !fonts.isEmpty {
            directives.append((["font-src"] + fonts).joined(separator: " "))
        }
        let connects = Self.sources(for: connectDomains)
        if !connects.isEmpty {
            directives.append((["connect-src"] + connects).joined(separator: " "))
        }
        return directives.joined(separator: "; ") + ";"
    }

    /// `<meta http-equiv="Content-Security-Policy" ...>` with the policy escaped for an HTML attribute.
    public func metaTag() -> String {
        "<meta http-equiv=\"Content-Security-Policy\" content=\"\(Self.escapeAttribute(headerValue))\">"
    }

    /// Returns `html` with the policy's meta tag placed before any other content.
    ///
    /// The tag goes right after `<head>` when nothing but a doctype or `<html>` tag comes before it.
    /// Otherwise a new head holding the tag is inserted at the start (after the doctype, if any),
    /// so no script or resource can load before the policy applies.
    ///
    /// Pages without their own viewport tag also get a mobile one, so they render at device width
    /// instead of a zoomed-out desktop width.
    public func inject(into html: String) -> String {
        let meta = metaTag() + (Self.hasViewport(html) ? "" : Self.viewportTag)
        if let head = html.range(of: Self.headStartTagPattern, options: [.regularExpression, .caseInsensitive]),
           Self.isDocumentPreamble(html[..<head.lowerBound]) {
            return String(html[..<head.upperBound]) + meta + String(html[head.upperBound...])
        }
        let wrapped = "<head>" + meta + "</head>"
        if let doctype = html.range(of: #"^[ \t\n\f\r]*<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return String(html[..<doctype.upperBound]) + wrapped + String(html[doctype.upperBound...])
        }
        return wrapped + html
    }

    static let viewportTag = #"<meta name="viewport" content="width=device-width, initial-scale=1">"#

    static func hasViewport(_ html: String) -> Bool {
        html.range(of: #"<meta[^>]+name\s*=\s*["']?viewport"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: Validation

    /// `https://host` or `https://*.host` for a valid domain, otherwise `nil`.
    ///
    /// Accepts an optional `http://` or `https://` prefix and ignores any path. Hosts must be
    /// lowercase letters, digits, dots, and hyphens with at least two labels; ports, quotes,
    /// spaces, semicolons, and keywords are rejected.
    public static func normalizedSource(for domain: String) -> String? {
        var text = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) {
            text.removeFirst(scheme.count)
        }
        if let slash = text.firstIndex(of: "/") {
            text = String(text[..<slash])
        }
        var isWildcard = false
        if text.hasPrefix("*.") {
            isWildcard = true
            text.removeFirst(2)
        }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !text.isEmpty, text.allSatisfy({ allowed.contains($0) }) else { return nil }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return nil }
        for label in labels {
            guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-") else { return nil }
        }
        return "https://" + (isWildcard ? "*." : "") + text
    }

    static func sources(for domains: [String]) -> [String] {
        var seen: Set<String> = []
        return domains.compactMap(normalizedSource).filter { seen.insert($0).inserted }
    }

    static func escapeAttribute(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            default: result.append(character)
            }
        }
        return result
    }

    // Start tags with well-formed attributes only, so a match ends exactly where the HTML parser ends
    // the tag. Quoted values may not hold `<` or `>`, so a regex never has to decide where such a tag
    // ends. Whitespace is HTML whitespace only: `\s` would also accept characters such as U+00A0,
    // which the parser treats as text that closes the head.
    // Anything unusual doesn't match, and `inject` falls back to a new head at the start.
    static let headStartTagPattern = #"<head(?:[ \t\n\f\r]+[^ \t\n\f\r"'<>=/]+(?:[ \t\n\f\r]*=[ \t\n\f\r]*(?:"[^"<>]*"|'[^'<>]*'|[^ \t\n\f\r"'<>=`]+))?)*[ \t\n\f\r]*>"#
    static let documentPreamblePattern = #"\A(?:[ \t\n\f\r]|<!doctype[^>]*>|<html(?:[ \t\n\f\r]+[^ \t\n\f\r"'<>=/]+(?:[ \t\n\f\r]*=[ \t\n\f\r]*(?:"[^"]*"|'[^']*'|[^ \t\n\f\r"'<>=`]+))?)*[ \t\n\f\r]*>)*\z"#

    /// Whether `text` holds only doctypes, `<html>` start tags, and HTML whitespace.
    ///
    /// Matched as one anchored pattern rather than by deleting tags, since deleting can join the
    /// leftovers into something that looks harmless (`<ht<!doctype x>ml>`).
    static func isDocumentPreamble(_ text: Substring) -> Bool {
        String(text).range(of: documentPreamblePattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
