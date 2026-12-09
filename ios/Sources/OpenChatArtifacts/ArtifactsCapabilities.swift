import Foundation
import OpenChatModels
import OpenChatCore

/// Creates artifacts: HTML pages, SVG images, Markdown documents, and code, opened in a full-screen viewer.
public struct ArtifactsCapability: ChatCapability {
    public static let toolName = "create_artifact"
    /// Larger content is refused so a runaway reply can't fill memory.
    public static let maximumContentLength = 2_000_000

    public let id = CapabilityID.artifact
    public let displayName = "Artifacts"
    public let systemImage = "doc.richtext"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    private static let log = OpenChatLog(category: "Artifacts.Capability")

    public init() {}

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.toolName,
                description: "Create a standalone artifact the person can open full screen, share, and rename: an HTML page, an SVG image, a Markdown document, or a code file. HTML must be self-contained, with inline CSS and JavaScript and no external resources.",
                parameters: .object(
                    properties: [
                        "title": .string(description: "Short, specific title."),
                        "contentType": .string(description: "Kind of content.", enumValues: ["html", "svg", "markdown", "code"]),
                        "content": .string(description: "The full content."),
                        "language": .string(description: "Programming language, for code only.")
                    ],
                    required: ["title", "contentType", "content"]
                )
            )
        ]
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard toolName == Self.toolName else { return .failure("This tool isn't available.") }
        let payload: ArtifactPayload
        do {
            payload = try ToolArguments(argumentsJSON).decode(ArtifactPayload.self)
        } catch {
            Self.log.error("create_artifact arguments failed to decode: \(error)")
            return .failure("The artifact couldn't be created because some details were missing.")
        }
        let title = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !payload.content.isEmpty else {
            return .failure("The artifact couldn't be created because it was empty.")
        }
        guard payload.content.utf8.count <= Self.maximumContentLength else {
            return .failure("The artifact is too large to show here.")
        }
        var cleaned = payload
        cleaned.title = title
        let artifact = Self.makeArtifact(cleaned)
        return .json(["status": "created", "title": .string(title), "contentType": .string(cleaned.contentType.rawValue)], artifacts: [artifact])
    }

    public static func makeArtifact(_ payload: ArtifactPayload, id: String = UUID().uuidString) -> ArtifactItem {
        ArtifactItem(
            id: id,
            kind: .artifact,
            title: payload.title,
            mimeType: ArtifactDocument.mimeType(for: payload.contentType),
            storage: .inline(payload.content),
            capabilityID: CapabilityID.artifact,
            payload: PayloadCoding.encode(payload)
        )
    }
}

/// Shows interactive HTML mini-apps inline in the chat, in a sandboxed web view.
public struct WidgetsCapability: ChatCapability {
    public static let toolName = "show_widget"
    public static let maximumHTMLLength = 512_000

    public let id = CapabilityID.interactiveWidget
    public let displayName = "Interactive widgets"
    public let systemImage = "square.grid.2x2"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.toolName,
                description: "Show a small interactive tool inline in the chat, such as a calculator or a chart with sliders. Use self-contained HTML with inline CSS and JavaScript and no network requests. The page can call window.openChatUI.sendFollowUp(text) to send a message for the person, window.openChatUI.copy(text) to copy text, and window.openChatUI.resize(height) to change its height. Use a transparent background and light text.",
                parameters: .object(
                    properties: [
                        "title": .string(description: "Short title shown above the widget."),
                        "html": .string(description: "Complete, self-contained HTML document."),
                        "height": .number(description: "Starting height in points, from 60 to 2000."),
                        "allowsFollowUp": .boolean(description: "Whether the widget may send follow-up messages.")
                    ],
                    required: ["title", "html"]
                )
            )
        ]
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard toolName == Self.toolName else { return .failure("This tool isn't available.") }
        let arguments = ToolArguments(argumentsJSON)
        guard let title = arguments.string("title"), let html = arguments.string("html") else {
            return .failure("The widget couldn't be shown because some details were missing.")
        }
        guard html.utf8.count <= Self.maximumHTMLLength else {
            return .failure("The widget is too large to show here.")
        }
        let range = WidgetBridgeMessage.heightRange
        let height = min(max(arguments.double("height") ?? 320, range.lowerBound), range.upperBound)
        let payload = InteractiveWidgetPayload(title: title, html: html, initialHeight: height, allowsFollowUp: arguments.bool("allowsFollowUp") ?? true)
        return .card(capabilityID: CapabilityID.interactiveWidget, title: title, payload: payload)
    }
}

/// Why a file couldn't be created. Each case maps to plain-language copy for the model.
public enum FileCreationFailure: Error, Sendable, Hashable {
    case missingName
    case missingContent
    case invalidEncoding
    case tooLarge

    public var message: String {
        switch self {
        case .missingName: return "The file needs a name."
        case .missingContent: return "The file couldn't be created because it was empty."
        case .invalidEncoding: return "The file contents couldn't be read."
        case .tooLarge: return "That file is too large. Files can be up to 5 MB."
        }
    }
}

/// Creates downloadable files (CSV, JSON, text, and others) shown as file cards with preview and Share.
public struct FilesCapability: ChatCapability {
    public static let toolName = "create_file"
    public static let maximumBytes = 5 * 1_024 * 1_024
    static let maximumFilenameLength = 120

    public let id = CapabilityID.file
    public let displayName = "Files"
    public let systemImage = "doc"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.toolName,
                description: "Create a file the person can preview and save, such as a CSV export, JSON data, or a text document. Provide UTF-8 text in `text`, or binary data as base64 in `base64Data`. Files can be up to 5 MB.",
                parameters: .object(
                    properties: [
                        "filename": .string(description: "File name with extension, for example \"report.csv\"."),
                        "mimeType": .string(description: "MIME type. Inferred from the extension when omitted."),
                        "text": .string(description: "File contents as UTF-8 text."),
                        "base64Data": .string(description: "File contents as base64, for binary files.")
                    ],
                    required: ["filename"]
                )
            )
        ]
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard toolName == Self.toolName else { return .failure("This tool isn't available.") }
        let arguments = ToolArguments(argumentsJSON)
        do {
            let artifact = try Self.makeFileArtifact(
                filename: arguments.string("filename") ?? "",
                mimeType: arguments.string("mimeType"),
                text: arguments.value["text"]?.stringValue,
                base64Data: arguments.string("base64Data")
            )
            let size = Self.byteCount(of: artifact)
            return .json(["status": "created", "filename": .string(artifact.filename ?? artifact.title), "bytes": .number(Double(size))], artifacts: [artifact])
        } catch let failure as FileCreationFailure {
            return .failure(failure.message)
        }
    }

    /// Validates and packages file contents. Text wins over base64 when both are given.
    public static func makeFileArtifact(filename rawName: String, mimeType: String?, text: String?, base64Data: String?, id: String = UUID().uuidString) throws -> ArtifactItem {
        guard let filename = sanitizedFilename(rawName) else { throw FileCreationFailure.missingName }
        let data: Data
        if let text, !text.isEmpty {
            data = Data(text.utf8)
        } else if let base64Data, !base64Data.isEmpty {
            guard let decoded = Data(base64Encoded: base64Data, options: .ignoreUnknownCharacters) else { throw FileCreationFailure.invalidEncoding }
            data = decoded
        } else {
            throw FileCreationFailure.missingContent
        }
        guard !data.isEmpty else { throw FileCreationFailure.missingContent }
        guard data.count <= maximumBytes else { throw FileCreationFailure.tooLarge }
        let type = mimeType.flatMap(validMIMEType) ?? TemporaryArtifactFile.mimeType(forFilename: filename)
        return ArtifactItem(
            id: id,
            kind: .file,
            title: filename,
            mimeType: type,
            filename: filename,
            storage: .data(data),
            capabilityID: CapabilityID.file,
            payload: PayloadCoding.encode(FilePayload(filename: filename, mimeType: type))
        )
    }

    /// The last path component with path separators, control characters, reserved characters,
    /// and leading dots removed, capped at 120 characters with the extension kept. `nil` if nothing is left.
    public static func sanitizedFilename(_ raw: String) -> String? {
        let lastComponent = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let forbidden = CharacterSet(charactersIn: ":*?\"<>|").union(.controlCharacters).union(.newlines)
        var cleaned = String(String.UnicodeScalarView(lastComponent.unicodeScalars.filter { !forbidden.contains($0) }))
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        guard cleaned.count > maximumFilenameLength else { return cleaned }
        if let dot = cleaned.lastIndex(of: "."), cleaned.distance(from: dot, to: cleaned.endIndex) <= 16 {
            let ext = String(cleaned[dot...])
            let base = String(cleaned[..<dot].prefix(maximumFilenameLength - ext.count))
            return base + ext
        }
        return String(cleaned.prefix(maximumFilenameLength))
    }

    static func validMIMEType(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces).lowercased()
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.+-_")
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { allowed.contains($0) } }) else { return nil }
        return trimmed
    }

    static func byteCount(of artifact: ArtifactItem) -> Int {
        if case .data(let data) = artifact.storage { return data.count }
        return 0
    }
}
