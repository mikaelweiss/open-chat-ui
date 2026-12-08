import Foundation
import Observation
import OpenChatModels
import OpenChatTransports

public enum ChatWorkspaceCommand: Sendable {
    case newSession(projectID: UUID? = nil)
    case selectSession(UUID)
    case enterIncognito
    case exitIncognito
    case togglePin(UUID)
    case deleteSession(UUID)
    case markUnread(UUID, Bool)
    case renameSession(UUID, String)
    case createProject(name: String, instructions: String)
    case updateProject(ChatProject)
    case archiveProject(UUID, Bool)
    case assignProject(conversationID: UUID, projectID: UUID?)
    case searchSessions(String)
}

/// Headless state for the sidebar and chat switching: conversation list, projects, Incognito, search.
@MainActor
@Observable
public final class ChatWorkspace {
    public private(set) var conversations: [ChatConversation] = []
    public private(set) var projects: [ChatProject] = []
    public private(set) var selectedConversationID: UUID?
    public private(set) var activeSession: ChatSession?
    public private(set) var isIncognito = false
    public private(set) var searchQuery = ""
    public private(set) var searchResults: [ChatConversation] = []
    /// Show `lastError?.userMessage` only.
    public private(set) var lastError: ChatError?

    @ObservationIgnored private let store: any ConversationStore
    @ObservationIgnored private let sessionFactory: @MainActor (ChatConversation) -> ChatSession
    @ObservationIgnored private let log = OpenChatLog(category: "ChatWorkspace")

    /// - Parameter sessionFactory: Builds a session for a conversation, wiring the transport,
    ///   capabilities, and store the host app uses.
    public init(store: any ConversationStore, sessionFactory: @escaping @MainActor (ChatConversation) -> ChatSession) {
        self.store = store
        self.sessionFactory = sessionFactory
    }

    // MARK: - Derived lists

    public var pinnedConversations: [ChatConversation] {
        conversations.filter(\.isPinned).sorted { $0.updatedAt > $1.updatedAt }
    }

    public var recentConversations: [ChatConversation] {
        conversations.filter { !$0.isPinned }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public var pinnedProjects: [ChatProject] {
        projects.filter { $0.isPinned && !$0.isArchived }
    }

    public var activeProjects: [ChatProject] {
        projects.filter { !$0.isArchived }
    }

    public func conversations(inProject projectID: UUID) -> [ChatConversation] {
        conversations.filter { $0.projectID == projectID }.sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: - Loading

    public func load() async {
        do {
            conversations = try await store.loadConversations().filter { !$0.isIncognito }
            projects = try await store.loadProjects()
        } catch {
            fail(error, "Loading history failed")
        }
    }

    // MARK: - Commands

    public func send(_ command: ChatWorkspaceCommand) {
        Task { await self.perform(command) }
    }

    public func perform(_ command: ChatWorkspaceCommand) async {
        switch command {
        case .newSession(let projectID):
            isIncognito = false
            activate(ChatConversation(projectID: projectID))
            selectedConversationID = nil

        case .selectSession(let id):
            guard var conversation = conversations.first(where: { $0.id == id }) else { return }
            isIncognito = false
            if conversation.isUnread {
                conversation.isUnread = false
                replace(conversation)
                await save(conversation)
            }
            activate(conversation)
            selectedConversationID = id

        case .enterIncognito:
            isIncognito = true
            selectedConversationID = nil
            activate(ChatConversation(isIncognito: true))

        case .exitIncognito:
            guard isIncognito else { return }
            // The Incognito conversation is discarded, never saved.
            activeSession?.send(.stopGeneration)
            isIncognito = false
            activate(ChatConversation())
            selectedConversationID = nil

        case .togglePin(let id):
            await mutateConversation(id) { $0.isPinned.toggle() }

        case .deleteSession(let id):
            conversations.removeAll { $0.id == id }
            searchResults.removeAll { $0.id == id }
            do {
                try await store.deleteConversation(id: id)
            } catch {
                fail(error, "Deleting conversation failed")
            }
            if activeSession?.conversation.id == id {
                activeSession?.send(.stopGeneration)
                activate(ChatConversation())
                selectedConversationID = nil
            }

        case .markUnread(let id, let unread):
            await mutateConversation(id) { $0.isUnread = unread }

        case .renameSession(let id, let title):
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            await mutateConversation(id) { $0.title = trimmed }

        case .createProject(let name, let instructions):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            projects.append(ChatProject(name: trimmed, instructions: instructions))
            await saveProjects()

        case .updateProject(var project):
            guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
            project.updatedAt = Date()
            projects[index] = project
            await saveProjects()
            if let session = activeSession, session.conversation.projectID == project.id {
                session.setProjectInstructions(project.instructions)
            }

        case .archiveProject(let id, let archived):
            guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
            projects[index].isArchived = archived
            projects[index].updatedAt = Date()
            await saveProjects()

        case .assignProject(let conversationID, let projectID):
            if let projectID, !projects.contains(where: { $0.id == projectID }) { return }
            await mutateConversation(conversationID) { $0.projectID = projectID }
            if let session = activeSession, session.conversation.id == conversationID {
                session.setProjectInstructions(projectInstructions(for: projectID))
            }

        case .searchSessions(let query):
            searchQuery = query
            searchResults = Self.search(query, in: conversations)
        }
    }

    // MARK: - Helpers

    static func search(_ query: String, in conversations: [ChatConversation]) -> [ChatConversation] {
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

    private func projectInstructions(for projectID: UUID?) -> String? {
        guard let projectID else { return nil }
        return projects.first { $0.id == projectID }?.instructions
    }

    private func activate(_ conversation: ChatConversation) {
        let session = sessionFactory(conversation)
        session.setProjectInstructions(projectInstructions(for: conversation.projectID))
        session.onConversationChange = { [weak self] conversation in
            self?.sync(conversation)
        }
        activeSession = session
    }

    /// Mirrors the active session's conversation into the list. Incognito and empty chats stay out.
    private func sync(_ conversation: ChatConversation) {
        guard !conversation.isIncognito, !conversation.isEmpty else { return }
        replace(conversation)
        if activeSession?.conversation.id == conversation.id, !isIncognito {
            selectedConversationID = conversation.id
        }
        if !searchQuery.isEmpty {
            searchResults = Self.search(searchQuery, in: conversations)
        }
    }

    private func replace(_ conversation: ChatConversation) {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.insert(conversation, at: 0)
        }
    }

    private func mutateConversation(_ id: UUID, _ update: @escaping (inout ChatConversation) -> Void) async {
        guard var conversation = conversations.first(where: { $0.id == id }) else { return }
        update(&conversation)
        replace(conversation)
        if let session = activeSession, session.conversation.id == id {
            session.updateConversationMetadata(update)
        }
        if !searchQuery.isEmpty {
            searchResults = Self.search(searchQuery, in: conversations)
        }
        await save(conversation)
    }

    private func save(_ conversation: ChatConversation) async {
        guard !conversation.isIncognito else { return }
        do {
            try await store.save(conversation)
        } catch {
            fail(error, "Saving conversation failed")
        }
    }

    private func saveProjects() async {
        do {
            try await store.saveProjects(projects)
        } catch {
            fail(error, "Saving projects failed")
        }
    }

    private func fail(_ error: any Error, _ context: String) {
        let chatError = ChatError.wrap(error)
        log.error("\(context): \(chatError.diagnosticMessage)")
        lastError = chatError.kind == .storageFailed ? chatError : ChatError(.storageFailed, diagnostic: chatError.diagnosticMessage)
    }
}
