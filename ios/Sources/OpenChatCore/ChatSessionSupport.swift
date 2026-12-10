import Foundation
import OpenChatModels
import OpenChatTransports

public struct ChatSessionConfiguration: Sendable, Hashable {
    public var model: String
    /// The host app's system prompt.
    public var baseInstructions: String?
    public var projectInstructions: String?
    public var skills: [ChatSkill]
    public var reasoningEffort: ReasoningEffort?
    public var historyMode: HistoryMode
    /// Upper bound on consecutive tool rounds in one turn, so a confused model can't loop forever.
    public var maxToolIterations: Int
    /// Runs responses as server-side background runs when the transport is a `ResumableChatTransport`.
    /// The run's ID is saved with the conversation, so leaving the app or relaunching it can re-attach.
    /// Incognito chats never use background runs.
    public var backgroundRuns: Bool

    public init(
        model: String,
        baseInstructions: String? = nil,
        projectInstructions: String? = nil,
        skills: [ChatSkill] = [],
        reasoningEffort: ReasoningEffort? = nil,
        historyMode: HistoryMode = .stateless,
        maxToolIterations: Int = 8,
        backgroundRuns: Bool = false
    ) {
        self.model = model
        self.baseInstructions = baseInstructions
        self.projectInstructions = projectInstructions
        self.skills = skills
        self.reasoningEffort = reasoningEffort
        self.historyMode = historyMode
        self.maxToolIterations = maxToolIterations
        self.backgroundRuns = backgroundRuns
    }

    /// Base instructions, project instructions, and enabled skills, separated by blank lines.
    public var combinedInstructions: String? {
        let pieces = [baseInstructions, projectInstructions] + skills.filter(\.isEnabled).map(\.instructions)
        let text = pieces
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        return text.isEmpty ? nil : text
    }
}

public enum ChatSessionCommand: Sendable {
    case sendMessage(text: String, attachments: [ChatAttachment] = [])
    case stopGeneration
    /// Drops everything after the last user message and asks again.
    case regenerate
    case resolveApproval(callID: String, decision: ApprovalDecision)
    case setFeedback(messageID: String, MessageFeedback?)
    /// Changes the title of an artifact or file in this chat. Blank titles are ignored.
    case renameArtifact(id: String, title: String)
    case setModel(String)
    case setReasoningEffort(ReasoningEffort?)
    /// Replaces a user message's text, drops everything after it, and asks again.
    case editAndResend(messageID: String, text: String)
    /// Turns a configured skill on or off for the rest of the session. Unknown IDs are ignored.
    case setSkillEnabled(id: String, enabled: Bool)
    case dismissError
    /// Lets a background run keep going on the server while this device stops listening, for example
    /// when the app moves to the background. Nothing is marked stopped; `resumeIfNeeded` picks it up later.
    case detach
    /// Re-attaches to a background run that is still in progress, if there is one.
    case resumeIfNeeded
}

public struct SessionSearchMatch: Sendable, Hashable, Identifiable {
    public var itemID: String
    public var role: MessageRole
    /// Text around the first match, with ellipses where it was cut.
    public var snippet: String
    public var matchCount: Int

    public var id: String { itemID }

    public init(itemID: String, role: MessageRole, snippet: String, matchCount: Int) {
        self.itemID = itemID
        self.role = role
        self.snippet = snippet
        self.matchCount = matchCount
    }
}

public struct OutlineEntry: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        /// A user prompt that starts a turn.
        case turn
        /// A heading inside an assistant response.
        case heading(level: Int)
    }

    public var id: String
    /// Item to scroll to.
    public var itemID: String
    public var title: String
    public var kind: Kind

    public init(id: String, itemID: String, title: String, kind: Kind) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.kind = kind
    }
}

/// Outputs sent back to the model when a tool doesn't run. Written for the model, not for people.
enum ToolRefusal {
    static func declined(toolName: String) -> String {
        JSONValue.object([
            "error": "declined",
            "message": .string("The person declined the \(toolName) tool call. Don't call it again unless they ask. Continue without it.")
        ]).jsonString()
    }

    static func blocked(toolName: String) -> String {
        JSONValue.object([
            "error": "blocked",
            "message": .string("The \(toolName) tool is turned off for this chat. Continue without it.")
        ]).jsonString()
    }

    static func unknown(toolName: String) -> String {
        JSONValue.object([
            "error": "unknown_tool",
            "message": .string("No tool named \(toolName) is available.")
        ]).jsonString()
    }

    static func failed(toolName: String) -> String {
        JSONValue.object([
            "error": "tool_failed",
            "message": .string("The \(toolName) tool couldn't finish.")
        ]).jsonString()
    }

    static func stopped(toolName: String) -> String {
        JSONValue.object([
            "error": "stopped",
            "message": .string("The person stopped the response before the \(toolName) tool ran.")
        ]).jsonString()
    }
}
