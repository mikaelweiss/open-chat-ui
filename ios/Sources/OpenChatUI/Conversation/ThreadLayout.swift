import Foundation

/// One tool call in a step group, with its result once it arrives.
public struct ToolStep: Sendable, Hashable, Identifiable {
    public var call: ToolCallItem
    public var result: ToolResultItem?

    public var id: String { call.id }

    public var isRunning: Bool { result == nil }
    public var failed: Bool { result?.isError ?? false }
}

/// A row in the message thread. The layout is pure so it can be tested without rendering.
public enum ThreadRow: Sendable, Hashable, Identifiable {
    case userMessage(MessageItem)
    case reasoning(ReasoningItem)
    case toolSteps(id: String, steps: [ToolStep])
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
        case .reasoning(let reasoning): return reasoning.id
        case .toolSteps(let id, _): return id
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
        case .reasoning(let reasoning): return reasoning.id
        case .approval(let call), .declined(let call): return call.id
        case .toolResult(let result, _): return result.id
        case .artifact(let artifact): return artifact.id
        case .toolSteps(_, let steps): return steps.first?.call.id
        case .pendingReply: return nil
        }
    }
}

public enum ThreadLayout {
    /// Groups conversation items into thread rows.
    ///
    /// - Consecutive tool calls that ran (or are running) collapse into one step group.
    /// - Pending calls become approval cards; declined or blocked calls become "Didn't run" rows.
    /// - Tool results render on their own only when `rendersToolResult` returns `true` for the
    ///   owning capability; otherwise they live inside the step group.
    /// - Empty completed reasoning is hidden; empty in-progress reasoning shows as "Thinking...".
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
        var pendingSteps: [ToolStep] = []
        var hasAssistantReply = false

        func flushSteps() {
            guard let first = pendingSteps.first else { return }
            rows.append(.toolSteps(id: "steps-" + first.call.id, steps: pendingSteps))
            pendingSteps.removeAll()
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
                flushSteps()
                rows.append(.reasoning(reasoning))

            case .toolCall(let call):
                switch call.approval {
                case .pending:
                    flushSteps()
                    rows.append(.approval(call))
                case .declined, .blocked:
                    flushSteps()
                    rows.append(.declined(call))
                case .notRequired, .allowedOnce, .allowedAlways:
                    pendingSteps.append(ToolStep(call: call, result: resultsByCallID[call.callID]))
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
        case .reasoning(let reasoning): return reasoning.status != .inProgress
        case .approval, .pendingReply: return false
        case .toolSteps(_, let steps): return !steps.contains(where: \.isRunning)
        default: return true
        }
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
        if case .object(let object)? = call.arguments {
            for key in targetArgumentKeys {
                if case .string(let value)? = object[key] {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
        }
        return humanize(call.name)
    }

    /// "Create reminder" for one step, "3 steps" for several.
    public static func groupTitle(for steps: [ToolStep]) -> String {
        guard steps.count != 1, !steps.isEmpty else {
            return steps.first.map { humanize($0.call.name) } ?? "Steps"
        }
        return "\(steps.count) steps"
    }

    public static func declinedTitle(for call: ToolCallItem) -> String {
        "Didn't run: " + title(for: call)
    }

    public static func declinedDetail(for call: ToolCallItem) -> String {
        call.approval == .blocked ? "This tool is turned off" : "This request was declined"
    }
}
