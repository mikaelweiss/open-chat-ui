import Foundation
import OpenChatModels
import UniformTypeIdentifiers

/// The displayable content of an `.artifact` item, from its payload or its storage.
struct ArtifactDocument: Sendable, Hashable {
    var title: String
    var contentType: ArtifactPayload.ContentType
    var content: String
    var language: String?

    init(title: String, contentType: ArtifactPayload.ContentType, content: String, language: String? = nil) {
        self.title = title
        self.contentType = contentType
        self.content = content
        self.language = language
    }

    init?(artifact: ArtifactItem) {
        if let payload = try? artifact.decodePayload(ArtifactPayload.self) {
            self.init(title: artifact.title, contentType: payload.contentType, content: payload.content, language: payload.language)
            return
        }
        let text: String?
        switch artifact.storage {
        case .inline(let value): text = value
        case .data(let data): text = String(data: data, encoding: .utf8)
        case .url: text = nil
        }
        guard let text else { return nil }
        self.init(title: artifact.title, contentType: Self.contentType(forMIMEType: artifact.mimeType), content: text)
    }

    static func contentType(forMIMEType mimeType: String) -> ArtifactPayload.ContentType {
        let base = mimeType.lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        switch base {
        case "text/html": return .html
        case "image/svg+xml": return .svg
        case "text/markdown": return .markdown
        default: return .code
        }
    }

    static func mimeType(for contentType: ArtifactPayload.ContentType) -> String {
        switch contentType {
        case .html: return "text/html"
        case .svg: return "image/svg+xml"
        case .markdown: return "text/markdown"
        case .code: return "text/plain"
        }
    }

    static func fileExtension(for contentType: ArtifactPayload.ContentType, language: String? = nil) -> String {
        switch contentType {
        case .html: return "html"
        case .svg: return "svg"
        case .markdown: return "md"
        case .code: return language.flatMap { codeExtensions[$0.lowercased()] } ?? "txt"
        }
    }

    /// File extensions for common code languages, by their usual Markdown label.
    static let codeExtensions: [String: String] = [
        "swift": "swift", "python": "py", "py": "py", "javascript": "js", "js": "js", "typescript": "ts",
        "ts": "ts", "tsx": "tsx", "jsx": "jsx", "kotlin": "kt", "java": "java", "go": "go", "rust": "rs",
        "ruby": "rb", "c": "c", "cpp": "cpp", "c++": "cpp", "csharp": "cs", "c#": "cs", "php": "php",
        "html": "html", "css": "css", "json": "json", "yaml": "yaml", "yml": "yml", "sql": "sql",
        "shell": "sh", "bash": "sh", "sh": "sh", "zsh": "sh", "markdown": "md", "xml": "xml"
    ]

    var typeLabel: String {
        switch contentType {
        case .html: return "HTML page"
        case .svg: return "SVG image"
        case .markdown: return "Document"
        case .code:
            if let language, !language.isEmpty { return "\(language.prefix(1).uppercased())\(language.dropFirst()) code" }
            return "Code"
        }
    }

    var systemImage: String {
        switch contentType {
        case .html: return "globe"
        case .svg: return "photo"
        case .markdown: return "doc.richtext"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// System font and colors that follow light and dark mode, for pages that bring no styling.
    static let defaultStyle = #"<meta name="color-scheme" content="light dark"><style>body{font:-apple-system-body;margin:20px;line-height:1.45}</style>"#

    /// A page with no stylesheet, `<style>` block, or inline style would show black text on the
    /// dark viewer.
    static func isUnstyled(_ html: String) -> Bool {
        let lowered = html.lowercased()
        return !lowered.contains("<style") && !lowered.contains("style=") && !lowered.contains("stylesheet")
    }

    /// Places the default style inside the head, after any doctype, so the page stays in standards mode.
    static func addingDefaultStyle(to html: String) -> String {
        for pattern in [#"<head(\s[^>]*)?>"#, #"<html(\s[^>]*)?>"#, #"<!doctype[^>]*>"#] {
            if let range = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                return String(html[..<range.upperBound]) + defaultStyle + String(html[range.upperBound...])
            }
        }
        return defaultStyle + html
    }

    /// HTML for the sandboxed web view. SVG is wrapped in a minimal centered page.
    var webHTML: String? {
        switch contentType {
        case .html:
            return Self.isUnstyled(content) ? Self.addingDefaultStyle(to: content) : content
        case .svg:
            return "<!doctype html><html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><style>html,body{margin:0;height:100%;background:transparent}body{display:flex;align-items:center;justify-content:center}svg{max-width:100%;max-height:100%}</style></head><body>\(content)</body></html>"
        case .markdown, .code:
            return nil
        }
    }
}

/// A generated file's name, type, and bytes.
struct FileDocument: Sendable, Hashable {
    var filename: String
    var mimeType: String
    var data: Data?

    init(artifact: ArtifactItem) {
        let payload = try? artifact.decodePayload(FilePayload.self)
        filename = payload?.filename ?? artifact.filename ?? artifact.title
        mimeType = payload?.mimeType ?? artifact.mimeType
        switch artifact.storage {
        case .data(let bytes):
            data = bytes
        case .inline(let text):
            data = payload?.data ?? Data(text.utf8)
        case .url(let url):
            data = payload?.data ?? (url.isFileURL ? try? Data(contentsOf: url) : nil)
        }
    }

    var fileExtension: String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return "" }
        return String(filename[filename.index(after: dot)...]).lowercased()
    }

    /// "CSV · 214 bytes", or just the format when the size is unknown.
    var detailText: String {
        let format = fileExtension.isEmpty ? "File" : fileExtension.uppercased()
        guard let data else { return format }
        return "\(format) · \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
    }

    var systemImage: String {
        switch fileExtension {
        case "csv", "tsv", "xlsx", "xls", "numbers": return "tablecells"
        case "pdf": return "doc.richtext"
        case "txt", "md", "rtf": return "doc.plaintext"
        case "json", "xml", "html", "js", "swift", "py", "css", "yml", "yaml": return "chevron.left.forwardslash.chevron.right"
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg": return "photo"
        case "zip", "gz", "tar": return "doc.zipper"
        case "mp3", "m4a", "wav": return "waveform"
        default: return "doc"
        }
    }
}

/// Writes artifact bytes to the temporary directory for QuickLook and sharing.
enum TemporaryArtifactFile {
    static func write(_ data: Data, filename: String, artifactID: String) -> URL? {
        let safeName = FilesCapability.sanitizedFilename(filename) ?? "File"
        let folderName = artifactID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "OpenChatArtifacts", directoryHint: .isDirectory)
            .appending(path: folderName.isEmpty ? "item" : folderName, directoryHint: .isDirectory)
        let url = directory.appending(path: safeName, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            OpenChatLog(category: "Artifacts.Files").error("Writing a temporary file failed: \(error)")
            return nil
        }
    }

    static func mimeType(forFilename filename: String) -> String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return "application/octet-stream" }
        let ext = String(filename[filename.index(after: dot)...])
        return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
    }
}
