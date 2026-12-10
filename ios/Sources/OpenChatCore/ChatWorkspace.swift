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
    /// Deletes the project. Its chats stay, outside any project.
    case deleteProject(UUID)
    case assignProject(conversationID: UUID, projectID: UUID?)
    case searchSessions(String)
    /// Reloads from the store and re-attaches the active chat's background run. Use when the app returns to the foreground.
    case refresh
    /// Opens a saved chat, for example from a push notification tap.
    case openConversation(UUID)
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

    /// Reloads conversations and projects from the store, so changes written elsewhere (for example
    /// by a server sync) show up, then re-attaches the active chat's background run if it has one.
    ///
    /// Returns once any re-attached response finishes or the session detaches.
    public func refresh() async {
        await reloadFromStore()
        await activeSession?.resumeIfNeeded()
    }

    /// Opens a saved conversation, for example when someone taps a push notification about a
    /// finished background run. Leaves Incognito, marks the chat read, and re-attaches its run if needed.
    public func openConversation(id: UUID) async {
        await reloadFromStore()
        var target = conversations.first { $0.id == id }
        if target == nil {
            do {
                if let loaded = try await store.loadConversation(id: id), !loaded.isIncognito {
                    replace(loaded)
                    target = loaded
                }
            } catch {
                fail(error, "Loading conversation failed")
            }
        }
        guard var conversation = target else {
            log.error("Can't open conversation \(id.uuidString): not in the store")
            return
        }
        if isIncognito {
            // The Incognito conversation is discarded, never saved.
            activeSession?.send(.stopGeneration)
            isIncognito = false
        }
        if conversation.isUnread {
            conversation.isUnread = false
            replace(conversation)
            await save(conversation)
        }
        if let session = activeSession, session.conversation.id == id {
            session.sync(from: conversation)
            if session.conversation.isUnread {
                session.updateConversationMetadata { $0.isUnread = false }
            }
        } else {
            activate(conversation)
        }
        selectedConversationID = id
        await activeSession?.resumeIfNeeded()
    }

    /// Stops listening to the active chat's background run without stopping it on the server.
    /// Use when the app moves to the background.
    public func detachActiveSession() async {
        await activeSession?.perform(.detach)
    }

    private func reloadFromStore() async {
        do {
            let loaded = try await store.loadConversations().filter { !$0.isIncognito }
            projects = try await store.loadProjects()
            conversations = loaded
        } catch {
            fail(error, "Refreshing history failed")
            return
        }
        if let session = activeSession, !session.conversation.isIncognito {
            if session.isGenerating {
                // The live copy is newer than anything stored.
                if !session.conversation.isEmpty { replace(session.conversation) }
            } else if let stored = conversations.first(where: { $0.id == session.conversation.id }),
                      stored.updatedAt >= session.conversation.updatedAt {
                session.sync(from: stored)
            }
        }
        if !searchQuery.isEmpty {
            await refreshSearchResults()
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
            if let session = activeSession, session.conversation.isEmpty, !session.isGenerating {
                session.updateConversationMetadata { conversation in
                    conversation.isIncognito = true
                    conversation.projectID = nil
                    conversation.isPinned = false
                    conversation.isUnread = false
                    conversation.previousResponseID = nil
                    conversation.activeRunID = nil
                    conversation.lastEventSequence = nil
                }
                session.setProjectInstructions(nil)
            } else {
                let carriedDraft = activeSession?.draft ?? ""
                activate(ChatConversation(isIncognito: true))
                activeSession?.draft = carriedDraft
            }

        case .exitIncognito:
            guard isIncognito else { return }
            isIncognito = false
            selectedConversationID = nil
            if let session = activeSession, session.conversation.isEmpty, !session.isGenerating {
                session.updateConversationMetadata { conversation in
                    conversation.isIncognito = false
                }
            } else {
                // The Incognito conversation is discarded, never saved.
                activeSession?.send(.stopGeneration)
                activate(ChatConversation())
            }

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

        case .deleteProject(let id):
            guard projects.contains(where: { $0.id == id }) else { return }
            projects.removeAll { $0.id == id }
            await saveProjects()
            for conversation in conversations where conversation.projectID == id {
                await mutateConversation(conversation.id) { $0.projectID = nil }
            }
            if let session = activeSession, session.conversation.projectID == nil {
                session.setProjectInstructions(nil)
            }

        case .assignProject(let conversationID, let projectID):
            if let projectID, !projects.contains(where: { $0.id == projectID }) { return }
            await mutateConversation(conversationID) { $0.projectID = projectID }
            if let session = activeSession, session.conversation.id == conversationID {
                session.setProjectInstructions(projectInstructions(for: projectID))
            }

        case .searchSessions(let query):
            searchQuery = query
            searchResults = Self.search(query, in: conversations)
            await refreshSearchResults()

        case .refresh:
            await refresh()

        case .openConversation(let id):
            await openConversation(id: id)
        }
    }

    // MARK: - Helpers

    static func search(_ query: String, in conversations: [ChatConversation]) -> [ChatConversation] {
        ConversationSearch.matches(query, in: conversations)
    }

    /// Adds the store's matches (full-text search for stores that index it) to the in-memory ones.
    /// The in-memory copy of a conversation wins, since it may be newer than the stored one.
    private func refreshSearchResults() async {
        let query = searchQuery
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            searchResults = []
            return
        }
        let stored: [ChatConversation]
        do {
            stored = try await store.searchConversations(query: query)
        } catch {
            log.error("Store search failed; using in-memory results: \(ChatError.wrap(error).diagnosticMessage)")
            return
        }
        // The query may have changed while the store was searching.
        guard query == searchQuery else { return }
        var merged = Self.search(query, in: conversations)
        var seen = Set(merged.map(\.id))
        for match in stored where !match.isIncognito && !seen.contains(match.id) {
            merged.append(conversations.first { $0.id == match.id } ?? match)
            seen.insert(match.id)
        }
        searchResults = merged.sorted { $0.updatedAt > $1.updatedAt }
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
