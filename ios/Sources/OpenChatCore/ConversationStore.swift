import Foundation
import OpenChatModels

/// Persists conversations and projects.
///
/// Every implementation must refuse to persist Incognito conversations: `save(_:)` silently
/// ignores a conversation whose `isIncognito` is `true`.
public protocol ConversationStore: Sendable {
    func loadConversations() async throws -> [ChatConversation]
    /// One conversation, or `nil` if it doesn't exist. Never returns an Incognito conversation.
    func loadConversation(id: UUID) async throws -> ChatConversation?
    /// Conversations whose title or message text matches `query`, newest first.
    func searchConversations(query: String) async throws -> [ChatConversation]
    func save(_ conversation: ChatConversation) async throws
    func deleteConversation(id: UUID) async throws
    func loadProjects() async throws -> [ChatProject]
    func saveProjects(_ projects: [ChatProject]) async throws
}

extension ConversationStore {
    /// Default: loads everything and picks one. Stores with an index should override it.
    public func loadConversation(id: UUID) async throws -> ChatConversation? {
        try await loadConversations().first { $0.id == id && !$0.isIncognito }
    }

    /// Default: case- and diacritic-insensitive substring search over everything loaded.
    public func searchConversations(query: String) async throws -> [ChatConversation] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return ConversationSearch.matches(needle, in: try await loadConversations().filter { !$0.isIncognito })
    }
}

/// In-memory conversation search shared by the workspace and the default store implementation.
enum ConversationSearch {
    static func matches(_ query: String, in conversations: [ChatConversation]) -> [ChatConversation] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return conversations
            .filter { conversation in
                conversation.title.range(of: needle, options: options) != nil
                    || conversation.messages.contains { $0.text.range(of: needle, options: options) != nil }
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
}

extension ChatWorkspace {
    /// The text around the first message match, for showing under a search result. `nil` when only
    /// the title matches.
    public static func searchSnippet(for query: String, in conversation: ChatConversation) -> String? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        for message in conversation.messages where message.role == .user || message.role == .assistant {
            if let range = message.text.range(of: needle, options: options) {
                return ChatSession.snippet(message.text, around: range)
            }
        }
        return nil
    }
}

/// Keeps everything in memory. Useful for previews, tests, and apps without history.
public actor InMemoryConversationStore: ConversationStore {
    private var conversations: [UUID: ChatConversation]
    private var projects: [ChatProject]

    public init(conversations: [ChatConversation] = [], projects: [ChatProject] = []) {
        var byID: [UUID: ChatConversation] = [:]
        for conversation in conversations where !conversation.isIncognito {
            byID[conversation.id] = conversation
        }
        self.conversations = byID
        self.projects = projects
    }

    public func loadConversations() async throws -> [ChatConversation] {
        conversations.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func save(_ conversation: ChatConversation) async throws {
        guard !conversation.isIncognito else { return }
        conversations[conversation.id] = conversation
    }

    public func deleteConversation(id: UUID) async throws {
        conversations[id] = nil
    }

    public func loadProjects() async throws -> [ChatProject] {
        projects
    }

    public func saveProjects(_ projects: [ChatProject]) async throws {
        self.projects = projects
    }
}

/// Stores one JSON file per conversation plus `projects.json` in a directory.
///
/// Writes are atomic. Files that can't be decoded are skipped and logged, so one corrupt
/// file never hides the rest of the history.
public actor JSONFileConversationStore: ConversationStore {
    public nonisolated let directory: URL
    private let log = OpenChatLog(category: "ConversationStore")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL) {
        self.directory = directory
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(style))
        }
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? style.parse(text) { return date }
            if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date")
        }
        self.decoder = decoder
    }

    /// Default location inside Application Support.
    public static func defaultDirectory() throws -> URL {
        do {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            return base.appending(path: "OpenChatUI/Conversations", directoryHint: .isDirectory)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Application Support unavailable: \(error)")
        }
    }

    private var projectsURL: URL {
        directory.appending(path: "projects.json")
    }

    private func conversationURL(_ id: UUID) -> URL {
        directory.appending(path: "conversation-\(id.uuidString).json")
    }

    private func ensureDirectory() throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't create \(directory.path): \(error)")
        }
    }

    public func loadConversations() async throws -> [ChatConversation] {
        let urls: [URL]
        do {
            guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
            urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't list \(directory.path): \(error)")
        }
        var conversations: [ChatConversation] = []
        for url in urls where url.lastPathComponent.hasPrefix("conversation-") && url.pathExtension == "json" {
            do {
                let data = try Data(contentsOf: url)
                let conversation = try decoder.decode(ChatConversation.self, from: data)
                if !conversation.isIncognito {
                    conversations.append(conversation)
                }
            } catch {
                log.error("Skipping unreadable conversation file \(url.lastPathComponent): \(error)")
            }
        }
        return conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func save(_ conversation: ChatConversation) async throws {
        guard !conversation.isIncognito else { return }
        try ensureDirectory()
        do {
            let data = try encoder.encode(conversation)
            try data.write(to: conversationURL(conversation.id), options: .atomic)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't save conversation \(conversation.id): \(error)")
        }
    }

    public func deleteConversation(id: UUID) async throws {
        let url = conversationURL(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't delete conversation \(id): \(error)")
        }
    }

    public func loadProjects() async throws -> [ChatProject] {
        guard FileManager.default.fileExists(atPath: projectsURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: projectsURL)
            return try decoder.decode([ChatProject].self, from: data)
        } catch {
            log.error("Skipping unreadable projects file: \(error)")
            return []
        }
    }

    public func saveProjects(_ projects: [ChatProject]) async throws {
        try ensureDirectory()
        do {
            let data = try encoder.encode(projects)
            try data.write(to: projectsURL, options: .atomic)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't save projects: \(error)")
        }
    }
}
