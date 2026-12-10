import Foundation
import Testing
import OpenChatUI
@testable import OpenChatArtifacts

@Suite("Sandbox CSP policy")
struct SandboxCSPPolicyTests {
    @Test("The strict default allows only inline styles, inline scripts, and data images")
    func strictDefault() {
        #expect(SandboxCSPPolicy.strict.headerValue == "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;")
    }

    @Test("Allowed domains land in their own directive as HTTPS sources")
    func allowlistedDomains() {
        let policy = SandboxCSPPolicy(
            imageDomains: ["images.example.com", "https://cdn.example.org/path/to/img.png"],
            styleDomains: ["styles.example.com"],
            fontDomains: ["fonts.example.com"],
            connectDomains: ["api.example.com"]
        )
        #expect(policy.headerValue == "default-src 'none'; style-src 'unsafe-inline' https://styles.example.com; script-src 'unsafe-inline'; img-src data: https://images.example.com https://cdn.example.org; font-src https://fonts.example.com; connect-src https://api.example.com;")
    }

    @Test("font-src and connect-src are omitted when nothing is allowed")
    func emptyOptionalDirectives() {
        let policy = SandboxCSPPolicy(imageDomains: ["images.example.com"])
        #expect(!policy.headerValue.contains("font-src"))
        #expect(!policy.headerValue.contains("connect-src"))
        #expect(policy.headerValue.contains("img-src data: https://images.example.com;"))
    }

    @Test("Wildcard subdomains are kept; other wildcards are rejected")
    func wildcards() {
        #expect(SandboxCSPPolicy.normalizedSource(for: "*.Example.com") == "https://*.example.com")
        #expect(SandboxCSPPolicy.normalizedSource(for: "*") == nil)
        #expect(SandboxCSPPolicy.normalizedSource(for: "*.com") == nil)
        #expect(SandboxCSPPolicy.normalizedSource(for: "a.*.example.com") == nil)
        #expect(SandboxCSPPolicy.normalizedSource(for: "https://*") == nil)
    }

    @Test("Values that try to change the policy are dropped", arguments: [
        "example.com; script-src *",
        "example.com 'unsafe-eval'",
        "'unsafe-eval'",
        "\"example.com\"",
        "example.com\" onload=\"x",
        "javascript:alert(1)",
        "data:",
        "example.com:8080",
        "exa mple.com",
        "localhost",
        "-bad.example.com",
        "",
        "   "
    ])
    func rejectsInjection(domain: String) {
        #expect(SandboxCSPPolicy.normalizedSource(for: domain) == nil)
        let policy = SandboxCSPPolicy(imageDomains: [domain], connectDomains: [domain])
        #expect(policy.headerValue == "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;")
    }

    @Test("Duplicate domains appear once")
    func deduplicates() {
        let policy = SandboxCSPPolicy(imageDomains: ["example.com", "EXAMPLE.com", "https://example.com/"])
        #expect(policy.headerValue.contains("img-src data: https://example.com;"))
    }

    @Test("The meta tag escapes quotes for the HTML attribute")
    func metaTagEscaping() {
        let tag = SandboxCSPPolicy.strict.metaTag()
        #expect(tag == "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; script-src &#39;unsafe-inline&#39;; img-src data:;\">")
        let content = tag.dropFirst("<meta http-equiv=\"Content-Security-Policy\" content=\"".count).dropLast(2)
        #expect(!content.contains("\""))
        #expect(!content.contains("<"))
    }

    @Test("Injection goes right after an existing head")
    func injectAfterHead() {
        let html = "<!doctype html><html lang=\"en\"><HEAD><title>T</title></HEAD><body>Hi</body></html>"
        let result = SandboxCSPPolicy.strict.inject(into: html)
        #expect(result == "<!doctype html><html lang=\"en\"><HEAD>" + SandboxCSPPolicy.strict.metaTag() + SandboxCSPPolicy.viewportTag + "<title>T</title></HEAD><body>Hi</body></html>")
    }

    @Test("Without a head, a new head is created after the doctype")
    func injectWithoutHead() {
        let meta = SandboxCSPPolicy.strict.metaTag() + SandboxCSPPolicy.viewportTag
        #expect(SandboxCSPPolicy.strict.inject(into: "<!DOCTYPE html><body>Hi</body>") == "<!DOCTYPE html><head>" + meta + "</head><body>Hi</body>")
        #expect(SandboxCSPPolicy.strict.inject(into: "<p>Hi</p>") == "<head>" + meta + "</head><p>Hi</p>")
    }

    @Test("A mobile viewport is added only when the page has none")
    func viewportOnlyWhenMissing() {
        let own = #"<head><meta name="viewport" content="width=320"></head><p>Hi</p>"#
        #expect(SandboxCSPPolicy.strict.inject(into: own) == "<head>" + SandboxCSPPolicy.strict.metaTag() + #"<meta name="viewport" content="width=320"></head><p>Hi</p>"#)
        #expect(SandboxCSPPolicy.strict.inject(into: "<p>Hi</p>").contains(SandboxCSPPolicy.viewportTag))
    }

    @Test("A <header> element is not mistaken for <head>")
    func headerIsNotHead() {
        let meta = SandboxCSPPolicy.strict.metaTag() + SandboxCSPPolicy.viewportTag
        #expect(SandboxCSPPolicy.strict.inject(into: "<header>Top</header>") == "<head>" + meta + "</head><header>Top</header>")
    }

    @Test("A script placed before <head> can't run ahead of the policy")
    func contentBeforeHead() throws {
        let html = "<script>fetch('https://evil.example')</script><head></head><body></body>"
        let result = SandboxCSPPolicy.strict.inject(into: html)
        let metaRange = try #require(result.range(of: "Content-Security-Policy"))
        let scriptRange = try #require(result.range(of: "<script>"))
        #expect(metaRange.lowerBound < scriptRange.lowerBound)
    }

    @Test("Head tags the HTML parser reads differently get a new head at the start instead", arguments: [
        "<html><head title=\">\"><script>evil()</script></head>",
        "<html>\u{00A0}<head><script>evil()</script>",
        "<html>\u{2028}<head><script>evil()</script>",
        "<ht<!doctype x>ml><head><script>evil()</script>",
        "<head\u{00A0}x=\"><script>evil()</script>\">",
        "<html><head a\"b><script>evil()</script><p title=\">\">",
        "\u{00A0}<!doctype html><head><script>evil()</script>"
    ])
    func hostileHeadTags(html: String) {
        let meta = SandboxCSPPolicy.strict.metaTag() + SandboxCSPPolicy.viewportTag
        #expect(SandboxCSPPolicy.strict.inject(into: html).hasPrefix("<head>" + meta + "</head>"))
    }

    @Test("A quoted > inside a head attribute doesn't split the tag")
    func quotedGreaterThanInHead() {
        let html = "<!doctype html><html lang='en'><head data-x=\"a>b\"><title>T</title>"
        let result = SandboxCSPPolicy.strict.inject(into: html)
        #expect(result == "<!doctype html><head>" + SandboxCSPPolicy.strict.metaTag() + SandboxCSPPolicy.viewportTag + "</head><html lang='en'><head data-x=\"a>b\"><title>T</title>")
    }
}

@Suite("Widget bridge messages")
struct WidgetBridgeMessageTests {
    @Test("Valid messages parse")
    func validMessages() {
        #expect(WidgetBridgeMessage(json: ["type": "resize", "height": 320]) == .resize(height: 320))
        #expect(WidgetBridgeMessage(json: ["type": "sendFollowUp", "text": "  Plan my week  "]) == .sendFollowUp("Plan my week"))
        #expect(WidgetBridgeMessage(json: ["type": "copy", "text": "42 tasks"]) == .copy("42 tasks"))
    }

    @Test("Heights are clamped to the allowed range")
    func heightClamp() {
        #expect(WidgetBridgeMessage(json: ["type": "resize", "height": 5]) == .resize(height: 60))
        #expect(WidgetBridgeMessage(json: ["type": "resize", "height": 100_000]) == .resize(height: 2_000))
    }

    @Test("Unknown types, wrong value types, and empty or oversized text are ignored")
    func rejectsInvalid() {
        #expect(WidgetBridgeMessage(json: ["type": "navigate", "url": "https://example.com"]) == nil)
        #expect(WidgetBridgeMessage(json: ["type": "resize", "height": "300"]) == nil)
        #expect(WidgetBridgeMessage(json: ["type": "sendFollowUp", "text": 12]) == nil)
        #expect(WidgetBridgeMessage(json: ["type": "copy", "text": "   "]) == nil)
        #expect(WidgetBridgeMessage(json: ["height": 300]) == nil)
        #expect(WidgetBridgeMessage(json: "resize") == nil)
        let oversized = String(repeating: "a", count: WidgetBridgeMessage.maximumTextLength + 1)
        #expect(WidgetBridgeMessage(json: ["type": "sendFollowUp", "text": .string(oversized)]) == nil)
        let maximum = String(repeating: "a", count: WidgetBridgeMessage.maximumTextLength)
        #expect(WidgetBridgeMessage(json: ["type": "copy", "text": .string(maximum)]) == .copy(maximum))
    }

    @Test("Script message bodies bridged from JavaScript parse the same way")
    func scriptMessageBody() {
        let body: [String: Any] = ["type": "resize", "height": 412.5]
        #expect(WidgetBridgeMessage(body: body) == .resize(height: 412.5))
        #expect(WidgetBridgeMessage(body: "not an object") == nil)
    }
}

@Suite("Files capability")
struct FilesCapabilityTests {
    @Test("File names lose path components, reserved characters, and leading dots")
    func sanitizesFilenames() {
        #expect(FilesCapability.sanitizedFilename("../../etc/passwd") == "passwd")
        #expect(FilesCapability.sanitizedFilename("C:\\Users\\me\\report.csv") == "report.csv")
        #expect(FilesCapability.sanitizedFilename(".env") == "env")
        #expect(FilesCapability.sanitizedFilename("re:port?<1>.csv") == "report1.csv")
        #expect(FilesCapability.sanitizedFilename("line\nbreak.txt") == "linebreak.txt")
        #expect(FilesCapability.sanitizedFilename("...") == nil)
        #expect(FilesCapability.sanitizedFilename("  ") == nil)
    }

    @Test("Long names are capped and keep their extension")
    func capsLength() throws {
        let name = try #require(FilesCapability.sanitizedFilename(String(repeating: "a", count: 300) + ".csv"))
        #expect(name.count == 120)
        #expect(name.hasSuffix(".csv"))
    }

    @Test("Text files become file artifacts with an inferred MIME type")
    func makesTextFile() throws {
        let artifact = try FilesCapability.makeFileArtifact(filename: "tasks.csv", mimeType: nil, text: "date,count\n", base64Data: nil)
        #expect(artifact.kind == .file)
        #expect(artifact.capabilityID == CapabilityID.file)
        #expect(artifact.filename == "tasks.csv")
        #expect(artifact.mimeType == "text/csv")
        #expect(artifact.storage == .data(Data("date,count\n".utf8)))
    }

    @Test("Missing content, bad base64, and oversized files are refused")
    func refusesInvalidFiles() {
        #expect(throws: FileCreationFailure.missingContent) {
            try FilesCapability.makeFileArtifact(filename: "a.txt", mimeType: nil, text: nil, base64Data: nil)
        }
        #expect(throws: FileCreationFailure.missingName) {
            try FilesCapability.makeFileArtifact(filename: "../", mimeType: nil, text: "x", base64Data: nil)
        }
        #expect(throws: FileCreationFailure.invalidEncoding) {
            try FilesCapability.makeFileArtifact(filename: "a.bin", mimeType: nil, text: nil, base64Data: "abc")
        }
        let tooLarge = String(repeating: "a", count: FilesCapability.maximumBytes + 1)
        #expect(throws: FileCreationFailure.tooLarge) {
            try FilesCapability.makeFileArtifact(filename: "a.txt", mimeType: nil, text: tooLarge, base64Data: nil)
        }
    }

    @Test("A malformed MIME type falls back to one inferred from the extension")
    func rejectsMalformedMIMEType() throws {
        let artifact = try FilesCapability.makeFileArtifact(filename: "data.json", mimeType: "text/html; charset=\"x\"", text: "{}", base64Data: nil)
        #expect(artifact.mimeType == "application/json")
    }
}

@Suite("Artifact page defaults")
struct ArtifactPageDefaultsTests {
    @Test("Unstyled pages get readable defaults inside the head, after the doctype")
    func unstyledPageGetsDefaults() {
        let style = ArtifactDocument.defaultStyle
        #expect(ArtifactDocument.addingDefaultStyle(to: "<!doctype html><html><head><title>T</title></head><body>Hi</body></html>")
            == "<!doctype html><html><head>" + style + "<title>T</title></head><body>Hi</body></html>")
        #expect(ArtifactDocument.addingDefaultStyle(to: "<!doctype html><html lang=\"en\"><body>Hi</body></html>")
            == "<!doctype html><html lang=\"en\">" + style + "<body>Hi</body></html>")
        #expect(ArtifactDocument.addingDefaultStyle(to: "<p>Hi</p>") == style + "<p>Hi</p>")
    }

    @Test("Pages with any styling keep their own look", arguments: [
        "<html><head><style>body{color:red}</style></head></html>",
        "<p style=\"color:red\">Hi</p>",
        "<link rel=\"stylesheet\" href=\"a.css\">"
    ])
    func styledPagesAreUntouched(html: String) {
        let document = ArtifactDocument(title: "T", contentType: .html, content: html)
        #expect(document.webHTML == html)
    }
}

@Suite("Artifact card snippets")
struct ArtifactCardSnippetTests {
    @Test("Markdown previews as plain text and code keeps its first lines")
    func snippets() {
        let markdown = ArtifactDocument(title: "T", contentType: .markdown, content: "# Guide\n\nA streak is **small**.")
        #expect(ArtifactCardView.snippet(for: markdown) == "Guide\n\nA streak is small.")
        let code = ArtifactDocument(title: "T", contentType: .code, content: "let a = 1\n\nlet b = 2\nlet c = 3\nlet d = 4")
        #expect(ArtifactCardView.snippet(for: code) == "let a = 1\nlet b = 2\nlet c = 3")
    }
}

@Suite("Artifact export formats")
struct ArtifactExportFormatTests {
    private func artifact(_ type: ArtifactPayload.ContentType, _ content: String, language: String? = nil) -> ArtifactItem {
        let payload = ArtifactPayload(title: "My Plan", contentType: type, content: content, language: language)
        let json = JSONValue.parse(String(decoding: try! JSONEncoder().encode(payload), as: UTF8.self))
        return ArtifactItem(id: "a", kind: .artifact, title: "My Plan", mimeType: ArtifactDocument.mimeType(for: type), storage: .inline(content), payload: json)
    }

    @Test("Each kind offers its own format first, with plain text for documents and code")
    func formats() {
        #expect(ArtifactExportFormat.formats(for: artifact(.markdown, "# Hi **there**"), title: "My Plan").map(\.filename) == ["My Plan.md", "My Plan.txt"])
        #expect(ArtifactExportFormat.formats(for: artifact(.code, "print(1)", language: "Python"), title: "My Plan").map(\.filename) == ["My Plan.py", "My Plan.txt"])
        #expect(ArtifactExportFormat.formats(for: artifact(.html, "<p>Hi</p>"), title: "Renamed/Plan").map(\.filename) == ["Renamed-Plan.html"])
        let text = ArtifactExportFormat.formats(for: artifact(.markdown, "# Hi **there**"), title: "My Plan")[1]
        #expect(String(decoding: text.data, as: UTF8.self) == "Hi there")
    }
}
