import Foundation
import Testing
import OpenChatCore
import OpenChatModels
import OpenChatTransports

@Suite("Conversation stores")
struct ConversationStoreTests {
    @Test("In-memory store refuses Incognito conversations")
    func inMemoryIncognito() async throws {
        let store = InMemoryConversationStore(conversations: [ChatConversation(title: "Seeded secret", isIncognito: true)])
        try await store.save(ChatConversation(title: "Secret", isIncognito: true))
        try await store.save(ChatConversation(title: "Normal"))
        let titles = try await store.loadConversations().map(\.title)
        #expect(titles == ["Normal"])
    }

    @Test("JSON file store round-trips conversations and projects")
    func jsonRoundTrip() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONFileConversationStore(directory: directory)

        // ISO 8601 keeps millisecond precision, so use whole-second dates for exact equality.
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let conversation = ChatConversation(
            title: "Trip",
            items: [
                .message(MessageItem(role: .user, text: "Plan it", createdAt: date)),
                .reasoning(ReasoningItem(summary: ["Thinking"], encryptedContent: "blob", startedAt: date)),
                .toolCall(ToolCallItem(callID: "c1", name: "search", argumentsJSON: "{}", origin: .mcp(serverID: "srv"), approval: .allowedOnce))
            ],
            createdAt: date,
            isPinned: true
        )
        let project = ChatProject(name: "Travel", instructions: "Prefer trains.", createdAt: date)
        try await store.save(conversation)
        try await store.saveProjects([project])

        let reopened = JSONFileConversationStore(directory: directory)
        let loaded = try await reopened.loadConversations()
        #expect(loaded.count == 1)
        #expect(loaded.first == conversation)
        #expect(loaded.first?.isPinned == true)
        #expect(try await reopened.loadProjects() == [project])

        try await reopened.deleteConversation(id: conversation.id)
        #expect(try await reopened.loadConversations().isEmpty)
    }

    @Test("JSON file store never writes Incognito conversations to disk")
    func jsonIncognito() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONFileConversationStore(directory: directory)
        try await store.save(ChatConversation(title: "Secret", items: [.message(MessageItem(role: .user, text: "hidden"))], isIncognito: true))

        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        #expect(files.isEmpty)
        #expect(try await store.loadConversations().isEmpty)
    }

    @Test("Corrupt files are skipped without hiding valid conversations")
    func corruptFileSkipped() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONFileConversationStore(directory: directory)
        try await store.save(ChatConversation(title: "Good"))
        try Data("{ not json".utf8).write(to: directory.appending(path: "conversation-\(UUID().uuidString).json"))
        try Data([0xFF, 0x00, 0xFE]).write(to: directory.appending(path: "projects.json"))

        #expect(try await store.loadConversations().map(\.title) == ["Good"])
        #expect(try await store.loadProjects().isEmpty)
    }
}

@MainActor
@Suite("ChatWorkspace")
struct ChatWorkspaceTests {
    private func makeWorkspace(store: InMemoryConversationStore, replies: [String] = []) -> ChatWorkspace {
        let transport = MockTransport(steps: replies.map { .events(MockTransport.textReply($0)) })
        return ChatWorkspace(store: store) { conversation in
            ChatSession(conversation: conversation, transport: transport, configuration: ChatSessionConfiguration(model: "m"), store: store)
        }
    }

    @Test("A new chat joins the list after its first message")
    func newSessionSync() async throws {
        let store = InMemoryConversationStore()
        let workspace = makeWorkspace(store: store, replies: ["Sure."])
        await workspace.perform(.newSession())
        #expect(workspace.conversations.isEmpty)

        let session = try #require(workspace.activeSession)
        await session.perform(.sendMessage(text: "Draft a toast"))
        #expect(workspace.conversations.map(\.title) == ["Draft a toast"])
        #expect(workspace.selectedConversationID == session.conversation.id)
        #expect(try await store.loadConversations().count == 1)
    }

    @Test("Incognito chats never appear in the list or the store")
    func incognitoIsolation() async throws {
        let store = InMemoryConversationStore()
        let workspace = makeWorkspace(store: store)
        await workspace.perform(.enterIncognito)
        #expect(workspace.isIncognito)
        let session = try #require(workspace.activeSession)
        #expect(session.conversation.isIncognito)

        await session.perform(.sendMessage(text: "Private question"))
        #expect(session.conversation.messages.count == 2)
        #expect(workspace.conversations.isEmpty)
        #expect(try await store.loadConversations().isEmpty)

        await workspace.perform(.exitIncognito)
        #expect(workspace.isIncognito == false)
        #expect(workspace.activeSession?.conversation.isIncognito == false)
        #expect(workspace.activeSession?.conversation.items.isEmpty == true)
    }

    @Test("Toggling Incognito on an empty chat keeps the active session and its unsent draft")
    func incognitoPreservesDraftOnEmptySession() async throws {
        let store = InMemoryConversationStore()
        let workspace = makeWorkspace(store: store)
        await workspace.perform(.newSession())
        let original = try #require(workspace.activeSession)
        original.draft = "Keep this typed text"

        await workspace.perform(.enterIncognito)
        #expect(workspace.isIncognito)
        #expect(workspace.activeSession === original)
        #expect(original.conversation.isIncognito)
        #expect(original.draft == "Keep this typed text")

        await workspace.perform(.exitIncognito)
        #expect(!workspace.isIncognito)
        #expect(workspace.activeSession === original)
        #expect(!original.conversation.isIncognito)
        #expect(original.draft == "Keep this typed text")
    }

    @Test("Pin, rename, mark unread, and delete update the list and the store")
    func conversationCommands() async throws {
        let older = ChatConversation(title: "Older", items: [.message(MessageItem(role: .user, text: "a"))], createdAt: Date(timeIntervalSince1970: 100))
        let newer = ChatConversation(title: "Newer", items: [.message(MessageItem(role: .user, text: "b"))], createdAt: Date(timeIntervalSince1970: 200))
        let store = InMemoryConversationStore(conversations: [older, newer])
        let workspace = makeWorkspace(store: store)
        await workspace.load()
        #expect(workspace.recentConversations.map(\.title) == ["Newer", "Older"])

        await workspace.perform(.togglePin(older.id))
        #expect(workspace.pinnedConversations.map(\.title) == ["Older"])
        #expect(workspace.recentConversations.map(\.title) == ["Newer"])

        await workspace.perform(.renameSession(newer.id, "  Renamed  "))
        await workspace.perform(.renameSession(newer.id, "   "))
        #expect(workspace.conversations.first { $0.id == newer.id }?.title == "Renamed")

        await workspace.perform(.markUnread(newer.id, true))
        #expect(workspace.conversations.first { $0.id == newer.id }?.isUnread == true)
        await workspace.perform(.selectSession(newer.id))
        #expect(workspace.conversations.first { $0.id == newer.id }?.isUnread == false)
        #expect(workspace.activeSession?.conversation.id == newer.id)

        // Renaming the active chat must survive the session's own later saves.
        await workspace.perform(.renameSession(newer.id, "Active rename"))
        #expect(workspace.activeSession?.conversation.title == "Active rename")

        await workspace.perform(.deleteSession(newer.id))
        #expect(workspace.conversations.map(\.id) == [older.id])
        #expect(workspace.activeSession?.conversation.id != newer.id)

        let stored = try await store.loadConversations()
        #expect(stored.map(\.title) == ["Older"])
        #expect(stored.first?.isPinned == true)
    }

    @Test("Projects can be created, updated, archived, and assigned")
    func projectCommands() async throws {
        let conversation = ChatConversation(title: "Chat", items: [.message(MessageItem(role: .user, text: "x"))])
        let store = InMemoryConversationStore(conversations: [conversation])
        let workspace = makeWorkspace(store: store)
        await workspace.load()

        await workspace.perform(.createProject(name: "  Garden  ", instructions: "Use metric."))
        await workspace.perform(.createProject(name: " ", instructions: ""))
        #expect(workspace.projects.map(\.name) == ["Garden"])
        var project = try #require(workspace.projects.first)

        await workspace.perform(.assignProject(conversationID: conversation.id, projectID: project.id))
        #expect(workspace.conversations(inProject: project.id).map(\.id) == [conversation.id])
        await workspace.perform(.assignProject(conversationID: conversation.id, projectID: UUID()))
        #expect(workspace.conversations.first?.projectID == project.id)

        project.isPinned = true
        project.name = "Backyard"
        await workspace.perform(.updateProject(project))
        #expect(workspace.pinnedProjects.map(\.name) == ["Backyard"])

        await workspace.perform(.archiveProject(project.id, true))
        #expect(workspace.activeProjects.isEmpty)
        #expect(workspace.pinnedProjects.isEmpty)
        #expect(try await store.loadProjects().first?.isArchived == true)
        #expect(try await store.loadConversations().first?.projectID == project.id)
    }

    @Test("Search snippets come from the first matching message, and title-only matches have none")
    func searchSnippets() {
        let conversation = ChatConversation(title: "Trip ideas", items: [
            .message(MessageItem(role: .user, text: "Where should we go?")),
            .message(MessageItem(role: .assistant, parts: [.text("Sintra is an easy day trip from Lisbon.")]))
        ])
        #expect(ChatWorkspace.searchSnippet(for: "sintra", in: conversation) == "Sintra is an easy day trip from Lisbon.")
        #expect(ChatWorkspace.searchSnippet(for: "trip ideas", in: conversation) == nil)
        #expect(ChatWorkspace.searchSnippet(for: "  ", in: conversation) == nil)
    }

    @Test("Deleting a project keeps its chats, outside any project")
    func deleteProjectKeepsChats() async throws {
        let conversation = ChatConversation(title: "Chat", items: [.message(MessageItem(role: .user, text: "x"))])
        let store = InMemoryConversationStore(conversations: [conversation])
        let workspace = makeWorkspace(store: store)
        await workspace.load()
        await workspace.perform(.createProject(name: "Garden", instructions: ""))
        let project = try #require(workspace.projects.first)
        await workspace.perform(.assignProject(conversationID: conversation.id, projectID: project.id))

        await workspace.perform(.deleteProject(project.id))
        #expect(workspace.projects.isEmpty)
        #expect(try await store.loadProjects().isEmpty)
        #expect(workspace.conversations.map(\.id) == [conversation.id])
        #expect(try await store.loadConversations().first?.projectID == nil)
    }

    @Test("New chats in a project get the project's instructions")
    func projectInstructionsApplied() async throws {
        let store = InMemoryConversationStore()
        let transport = MockTransport()
        let workspace = ChatWorkspace(store: store) { conversation in
            ChatSession(conversation: conversation, transport: transport, configuration: ChatSessionConfiguration(model: "m", baseInstructions: "Base."))
        }
        await workspace.perform(.createProject(name: "Garden", instructions: "Use metric."))
        let projectID = try #require(workspace.projects.first?.id)
        await workspace.perform(.newSession(projectID: projectID))
        await workspace.activeSession?.perform(.sendMessage(text: "Hi"))
        #expect(transport.requests.first?.instructions == "Base.\n\nUse metric.")
    }

    @Test("Search matches titles and message text, ignoring case and accents")
    func searchSessions() async {
        let store = InMemoryConversationStore(conversations: [
            ChatConversation(title: "Résumé tips", items: [.message(MessageItem(role: .user, text: "help"))]),
            ChatConversation(title: "Dinner", items: [.message(MessageItem(role: .user, text: "A RESUME question"))]),
            ChatConversation(title: "Other", items: [.message(MessageItem(role: .user, text: "nothing"))])
        ])
        let workspace = makeWorkspace(store: store)
        await workspace.load()
        await workspace.perform(.searchSessions("resume"))
        #expect(Set(workspace.searchResults.map(\.title)) == ["Résumé tips", "Dinner"])
        await workspace.perform(.searchSessions(""))
        #expect(workspace.searchResults.isEmpty)
    }
}
