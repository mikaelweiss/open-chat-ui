import Foundation

public struct ChatConversation: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var title: String
    public var items: [ChatItem]
    public var createdAt: Date
    public var updatedAt: Date
    public var projectID: UUID?
    public var isPinned: Bool
    public var isUnread: Bool
    /// Incognito conversations are never written to a persistent store.
    public var isIncognito: Bool
    public var modelID: String?
    public var reasoningEffort: ReasoningEffort?
    /// Last provider response ID, used only with stateful history.
    public var previousResponseID: String?
    /// Server-side background run still producing this conversation's latest response.
    /// Set while a resumable run is in flight so the app can re-attach after a relaunch.
    public var activeRunID: String?
    /// Last stream event sequence number applied from `activeRunID`, used to resume without duplicates.
    public var lastEventSequence: Int?

    public init(
        id: UUID = UUID(),
        title: String = ChatConversation.untitled,
        items: [ChatItem] = [],
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        projectID: UUID? = nil,
        isPinned: Bool = false,
        isUnread: Bool = false,
        isIncognito: Bool = false,
        modelID: String? = nil,
        reasoningEffort: ReasoningEffort? = nil,
        previousResponseID: String? = nil,
        activeRunID: String? = nil,
        lastEventSequence: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.items = items
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.projectID = projectID
        self.isPinned = isPinned
        self.isUnread = isUnread
        self.isIncognito = isIncognito
        self.modelID = modelID
        self.reasoningEffort = reasoningEffort
        self.previousResponseID = previousResponseID
        self.activeRunID = activeRunID
        self.lastEventSequence = lastEventSequence
    }

    public static let untitled = "New chat"

    public var messages: [MessageItem] {
        items.compactMap(\.message)
    }

    public var isEmpty: Bool {
        items.isEmpty
    }

    /// A short title derived from the first user message.
    public static func suggestedTitle(from text: String, maxLength: Int = 48) -> String {
        let collapsed = text
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return untitled }
        guard collapsed.count > maxLength else { return collapsed }
        let prefix = collapsed.prefix(maxLength)
        if let lastSpace = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: lastSpace) > maxLength / 2 {
            return String(prefix[..<lastSpace]) + "…"
        }
        return String(prefix) + "…"
    }
}

public struct ChatProject: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    /// Instructions prepended to every conversation in the project.
    public var instructions: String
    public var isPinned: Bool
    public var isArchived: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        instructions: String = "",
        isPinned: Bool = false,
        isArchived: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.instructions = instructions
        self.isPinned = isPinned
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}
