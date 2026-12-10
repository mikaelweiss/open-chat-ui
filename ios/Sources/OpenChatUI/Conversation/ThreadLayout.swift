import Foundation

/// One tool call in a step group, with its result once it arrives.
public struct ToolStep: Sendable, Hashable, Identifiable {
    public var call: ToolCallItem
    public var result: ToolResultItem?

    public var id: String { call.id }

    public var isRunning: Bool { result == nil }
    public var failed: Bool { result?.isError ?? false }
}

/// One piece of work in an activity row: a stretch of reasoning or a tool call.
public enum ActivityEntry: Sendable, Hashable, Identifiable {
    case thought(ReasoningItem)
    case tool(ToolStep)

    public var id: String {
        switch self {
        case .thought(let reasoning): return reasoning.id
        case .tool(let step): return step.call.id
        }
    }

    public var isRunning: Bool {
        switch self {
        case .thought(let reasoning): return reasoning.status == .inProgress
        case .tool(let step): return step.isRunning
        }
    }
}

/// A row in the message thread. The layout is pure so it can be tested without rendering.
public enum ThreadRow: Sendable, Hashable, Identifiable {
    case userMessage(MessageItem)
    /// Reasoning and tool calls between two visible outputs, shown as one line.
    case activity(id: String, entries: [ActivityEntry])
    case approval(ToolCallItem)
    case declined(ToolCallItem)
    case toolResult(ToolResultItem, capabilityID: String)
    case artifact(ArtifactItem)
    case assistantMessage(MessageItem, showsActions: Bool, isFirstReply: Bool)
    /// Shown while a reply is starting and nothing visible has streamed yet.
    case pendingReply

    public var id: String {
        switch self {
        case .userMessage(let message): return message.id
        case .activity(let id, _): return id
        case .approval(let call): return "approval-" + call.id
        case .declined(let call): return "declined-" + call.id
        case .toolResult(let result, _): return result.id
        case .artifact(let artifact): return artifact.id
        case .assistantMessage(let message, _, _): return message.id
        case .pendingReply: return "pending-reply"
        }
    }

    /// The conversation item to scroll to for this row.
    public var itemID: String? {
        switch self {
        case .userMessage(let message), .assistantMessage(let message, _, _): return message.id
        case .activity(_, let entries): return entries.first?.id
        case .approval(let call), .declined(let call): return call.id
        case .toolResult(let result, _): return result.id
        case .artifact(let artifact): return artifact.id
        case .pendingReply: return nil
        }
    }
}

public enum ThreadLayout {
    /// Groups conversation items into thread rows.
    ///
    /// - Consecutive reasoning and tool calls that ran (or are running) collapse into one activity row.
    /// - Pending calls become approval cards; declined or blocked calls become "Didn't run" rows.
    /// - Tool results render on their own only when `rendersToolResult` returns `true` for the
    ///   owning capability; otherwise they live inside the step group.
    /// - Empty completed reasoning is hidden; empty in-progress reasoning shows as "Thinking...".
    /// - A trailing activity row stands in for the pending indicator; it stays live until output starts.
    /// - Only the last completed assistant message of each turn gets the action bar.
    public static func rows(
        items: [ChatItem],
        isGenerating: Bool,
        rendersToolResult: (String) -> Bool = { _ in false }
    ) -> [ThreadRow] {
        var resultsByCallID: [String: ToolResultItem] = [:]
        var callsByCallID: [String: ToolCallItem] = [:]
        for item in items {
            if case .toolResult(let result) = item { resultsByCallID[result.callID] = result }
            if case .toolCall(let call) = item { callsByCallID[call.callID] = call }
        }

        var rows: [ThreadRow] = []
        var pendingEntries: [ActivityEntry] = []
        var hasAssistantReply = false

        func flushSteps() {
            guard let first = pendingEntries.first else { return }
            rows.append(.activity(id: first.id, entries: pendingEntries))
            pendingEntries.removeAll()
        }

        for item in items {
            switch item {
            case .message(let message):
                switch message.role {
                case .user:
                    flushSteps()
                    rows.append(.userMessage(message))
                case .assistant:
                    let hasContent = !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !message.attachments.isEmpty
                    guard hasContent else { continue }
                    flushSteps()
                    rows.append(.assistantMessage(message, showsActions: false, isFirstReply: !hasAssistantReply))
                    hasAssistantReply = true
                case .system, .developer:
                    continue
                }

            case .reasoning(let reasoning):
                guard reasoning.hasVisibleContent || reasoning.status == .inProgress else { continue }
                pendingEntries.append(.thought(reasoning))

            case .toolCall(let call):
                switch call.approval {
                case .pending:
                    flushSteps()
                    rows.append(.approval(call))
                case .declined, .blocked:
                    flushSteps()
                    rows.append(.declined(call))
                case .notRequired, .allowedOnce, .allowedAlways:
                    pendingEntries.append(.tool(ToolStep(call: call, result: resultsByCallID[call.callID])))
                }

            case .toolResult(let result):
                guard !result.isError,
                      let capabilityID = callsByCallID[result.callID]?.capabilityID,
                      rendersToolResult(capabilityID) else { continue }
                flushSteps()
                rows.append(.toolResult(result, capabilityID: capabilityID))

            case .artifact(let artifact):
                flushSteps()
                rows.append(.artifact(artifact))
            }
        }
        flushSteps()

        markActionRows(&rows, isGenerating: isGenerating)

        if isGenerating, needsPendingIndicator(after: rows.last) {
            rows.append(.pendingReply)
        }
        return rows
    }

    /// The newest user message, which a sent turn scrolls to the top of the thread.
    public static func latestUserMessageID(in rows: [ThreadRow]) -> String? {
        for row in rows.reversed() {
            if case .userMessage(let message) = row { return message.id }
        }
        return nil
    }

    /// Space below the latest turn so its user message can rest at the top of the viewport while the
    /// reply fills in underneath. Zero once the turn is taller than the viewport.
    public static func trailingSpace(viewportHeight: Double, latestTurnHeight: Double?) -> Double {
        max(0, viewportHeight - (latestTurnHeight ?? 0))
    }

    private static func markActionRows(_ rows: inout [ThreadRow], isGenerating: Bool) {
        var lastAssistantIndex: Int?
        func close(isFinalTurn: Bool) {
            defer { lastAssistantIndex = nil }
            guard let index = lastAssistantIndex, case .assistantMessage(let message, _, let isFirst) = rows[index] else { return }
            guard message.status != .inProgress, !(isFinalTurn && isGenerating) else { return }
            rows[index] = .assistantMessage(message, showsActions: true, isFirstReply: isFirst)
        }
        for index in rows.indices {
            switch rows[index] {
            case .userMessage:
                close(isFinalTurn: false)
            case .assistantMessage:
                lastAssistantIndex = index
            default:
                continue
            }
        }
        close(isFinalTurn: true)
    }

    private static func needsPendingIndicator(after row: ThreadRow?) -> Bool {
        switch row {
        case .assistantMessage(let message, _, _): return message.status != .inProgress
        case .activity, .approval, .pendingReply: return false
        default: return true
        }
    }
}

/// Plain-language text for activity rows and their Summary sheet.
public enum ActivityFormatter {
    public static func isRunning(_ entries: [ActivityEntry]) -> Bool {
        entries.contains(where: \.isRunning)
    }

    /// While running: the newest thought or the running tool. Done: the only tool, "N steps" for
    /// several, or the first thought when no tool ran.
    public static func title(for entries: [ActivityEntry]) -> String {
        if isRunning(entries), let last = entries.last {
            switch last {
            case .tool(let step): return ToolStepFormatter.toolTitle(for: step.call)
            case .thought(let reasoning): return thoughtLines(reasoning).last.map(headline) ?? "Thinking..."
            }
        }
        let tools = entries.compactMap { entry -> ToolStep? in
            if case .tool(let step) = entry { return step }
            return nil
        }
        switch tools.count {
        case 0:
            for case .thought(let reasoning) in entries {
                if let first = thoughtLines(reasoning).first { return headline(first) }
            }
            return "Summary"
        case 1:
            return ToolStepFormatter.toolTitle(for: tools[0].call)
        default:
            return "\(tools.count) steps"
        }
    }

    /// Reasoning split into one line per bullet, without list markers.
    public static func thoughtLines(_ reasoning: ReasoningItem) -> [String] {
        let paragraphs = reasoning.summary.isEmpty ? [reasoning.content] : reasoning.summary
        return paragraphs
            .flatMap { $0.components(separatedBy: "\n") }
            .map(withoutListMarker)
            .filter { !$0.isEmpty }
    }

    /// Drops a leading "- ", "* ", or "• " but keeps emphasis such as "**bold**".
    static func withoutListMarker(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for marker in ["- ", "* ", "• "] where trimmed.hasPrefix(marker) {
            return String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    /// The first sentence of a line, as plain text.
    static func headline(_ line: String) -> String {
        let plain = MarkdownInlineParser.plainText(MarkdownInlineParser().parse(line))
        if let end = plain.firstIndex(where: { $0 == "." || $0 == "\n" }) {
            return String(plain[...end])
        }
        return plain
    }
}

/// Plain-language titles for tool rows.
public enum ToolStepFormatter {
    /// `create_reminder`, `createReminder`, and `create-reminder` all become "Create reminder".
    public static func humanize(_ toolName: String) -> String {
        var words: [String] = []
        var current = ""
        for character in toolName {
            if character == "_" || character == "-" || character == "." || character == " " {
                if !current.isEmpty { words.append(current); current = "" }
            } else if character.isUppercase, !current.isEmpty, current.last?.isLowercase == true {
                words.append(current)
                current = String(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current) }
        guard !words.isEmpty else { return "Tool" }
        let sentence = words.map { $0.lowercased() }.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    /// The capability's name for the tool, else the humanized tool name.
    public static func toolTitle(for call: ToolCallItem) -> String {
        if let title = call.displayTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return humanize(call.name)
    }

    public static func title(for call: ToolCallItem) -> String {
        if let summary = call.approvalSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        return humanize(call.name)
    }

    /// Argument keys that name what a call acts on, most specific first.
    static let targetArgumentKeys = ["title", "name", "recipient", "query"]

    /// What the call acts on, such as a reminder's title, or the humanized tool name when no
    /// argument names a target.
    public static func targetSummary(for call: ToolCallItem) -> String {
        target(of: call) ?? humanize(call.name)
    }

    /// The argument that names what the call acts on, if any.
    public static func target(of call: ToolCallItem) -> String? {
        guard case .object(let object)? = call.arguments else { return nil }
        for key in targetArgumentKeys {
            if case .string(let value)? = object[key] {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }


    public static func declinedTitle(for call: ToolCallItem) -> String {
        "Didn't run: " + title(for: call)
    }

    public static func declinedDetail(for call: ToolCallItem) -> String {
        call.approval == .blocked ? "This tool is turned off" : "This request was declined"
    }
}
