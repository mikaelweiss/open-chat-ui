import Foundation
import Testing
@testable import OpenChatCore
import OpenChatModels

@Suite("SQLite conversation store")
struct SQLiteConversationStoreTests {
    private func temporaryDatabaseURL() -> URL {
        temporaryDirectory().appending(path: "chat.sqlite")
    }

    private func conversation(
        _ title: String,
        _ texts: [String] = [],
        updatedAt: TimeInterval = 1_800_000_000,
        isIncognito: Bool = false
    ) -> ChatConversation {
        let date = Date(timeIntervalSince1970: updatedAt)
        return ChatConversation(
            title: title,
            items: texts.enumerated().map { offset, text in
                .message(MessageItem(role: offset.isMultiple(of: 2) ? .user : .assistant, text: text, createdAt: date))
            },
            createdAt: date,
            isIncognito: isIncognito
        )
    }

    @Test("Round-trips every conversation and project field, including background-run state")
    func roundTrip() async throws {
        let store = try SQLiteConversationStore.inMemory()
        // Sub-millisecond dates catch any lossy date encoding.
        let date = Date(timeIntervalSince1970: 1_800_000_000.123_456)
        let projectID = UUID()
        let original = ChatConversation(
            title: "Trip",
            items: [
                .message(MessageItem(role: .user, parts: [.text("Plan it"), .image(ChatAttachment(kind: .image, filename: "a.png", mimeType: "image/png", data: Data([1, 2, 3])))], createdAt: date)),
                .reasoning(ReasoningItem(summary: ["Thinking"], encryptedContent: "blob", startedAt: date)),
                .toolCall(ToolCallItem(callID: "c1", name: "lookup", argumentsJSON: "{}", origin: .mcp(serverID: "docs"), approval: .pending)),
                .toolResult(ToolResultItem(callID: "c1", name: "lookup", output: "ok", createdAt: date)),
                .message(MessageItem(id: "msg_1", role: .assistant, parts: [.text("Partial")], status: .inProgress, createdAt: date))
            ],
            createdAt: date,
            projectID: projectID,
            isPinned: true,
            isUnread: true,
            modelID: "m",
            reasoningEffort: .high,
            previousResponseID: "resp_0",
            activeRunID: "resp_1",
            lastEventSequence: 42
        )
        let projects = [
            ChatProject(id: projectID, name: "Travel", instructions: "Prefer trains.", isPinned: true, createdAt: date),
            ChatProject(name: "Archive", isArchived: true, createdAt: date)
        ]
        try await store.save(original)
        try await store.saveProjects(projects)

        #expect(try await store.loadConversations() == [original])
        let loaded = try #require(try await store.loadConversation(id: original.id))
        #expect(loaded == original)
        #expect(loaded.activeRunID == "resp_1")
        #expect(loaded.lastEventSequence == 42)
        #expect(try await store.loadProjects() == projects)

        // Saving again replaces the row rather than adding one, and clears run state.
        var finished = original
        finished.activeRunID = nil
        finished.lastEventSequence = nil
        try await store.save(finished)
        #expect(try await store.loadConversations() == [finished])

        // Projects are replaced as a whole, in order.
        try await store.saveProjects([projects[1]])
        #expect(try await store.loadProjects() == [projects[1]])
    }

    @Test("Data survives closing and reopening the database file")
    func persistsAcrossReopen() async throws {
        let url = temporaryDatabaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let older = conversation("Older", ["one"], updatedAt: 1_000)
        let newer = conversation("Newer", ["two"], updatedAt: 2_000)
        do {
            let store = try SQLiteConversationStore(url: url)
            try await store.save(older)
            try await store.save(newer)
            try await store.saveProjects([ChatProject(name: "Garden")])
            // On-disk databases run in WAL mode, which keeps a -wal file while open.
            #expect(FileManager.default.fileExists(atPath: url.path + "-wal"))
        }
        #expect(FileManager.default.fileExists(atPath: url.path))

        let reopened = try SQLiteConversationStore(url: url)
        #expect(try await reopened.loadConversations().map(\.title) == ["Newer", "Older"])
        #expect(try await reopened.loadProjects().map(\.name) == ["Garden"])
        #expect(try await reopened.searchConversations(query: "two").map(\.id) == [newer.id])
    }

    @Test("Incognito conversations are never written or returned")
    func incognitoRefused() async throws {
        let store = try SQLiteConversationStore.inMemory()
        let secret = conversation("Secret plan", ["hidden words"], isIncognito: true)
        try await store.save(secret)
        #expect(try await store.loadConversations().isEmpty)
        #expect(try await store.loadConversation(id: secret.id) == nil)
        #expect(try await store.searchConversations(query: "hidden").isEmpty)
        #expect(try await store.searchConversations(query: "Secret").isEmpty)
    }

    @Test("Loading one conversation returns only that row")
    func loadSingle() async throws {
        let store = try SQLiteConversationStore.inMemory()
        let first = conversation("First", ["a"])
        let second = conversation("Second", ["b"])
        try await store.save(first)
        try await store.save(second)
        #expect(try await store.loadConversation(id: second.id) == second)
        #expect(try await store.loadConversation(id: UUID()) == nil)
    }

    @Test("Deleting a conversation removes it from search too")
    func deleteRemovesFromSearch() async throws {
        let store = try SQLiteConversationStore.inMemory()
        let doomed = conversation("Lisbon trip", ["tram 28"])
        let kept = conversation("Porto trip", ["tram museum"])
        try await store.save(doomed)
        try await store.save(kept)
        #expect(Set(try await store.searchConversations(query: "tram").map(\.id)) == [doomed.id, kept.id])

        try await store.deleteConversation(id: doomed.id)
        try await store.deleteConversation(id: UUID())
        #expect(try await store.searchConversations(query: "tram").map(\.id) == [kept.id])
        #expect(try await store.searchConversations(query: "Lisbon").isEmpty)
        #expect(try await store.loadConversation(id: doomed.id) == nil)
    }

    @Test("Search ignores case and accents, matches prefixes, and follows edits")
    func searchMatching() async throws {
        let store = try SQLiteConversationStore.inMemory()
        var cafe = conversation("Café in São Paulo", ["Where's a naïve résumé template?", "Here's one."], updatedAt: 2_000)
        let other = conversation("Lisbon", ["Pastéis de nata"], updatedAt: 1_000)
        try await store.save(cafe)
        try await store.save(other)

        #expect(try await store.searchConversations(query: "cafe").map(\.id) == [cafe.id])
        #expect(try await store.searchConversations(query: "SAO paulo").map(\.id) == [cafe.id])
        #expect(try await store.searchConversations(query: "naive resume").map(\.id) == [cafe.id])
        #expect(try await store.searchConversations(query: "Lisb").map(\.id) == [other.id])
        #expect(try await store.searchConversations(query: "pasteis").map(\.id) == [other.id])
        #expect(try await store.searchConversations(query: "\"café\"").map(\.id) == [cafe.id])
        #expect(try await store.searchConversations(query: "where's").map(\.id) == [cafe.id])

        cafe.title = "Coffee"
        cafe.items = [.message(MessageItem(role: .user, text: "Espresso"))]
        try await store.save(cafe)
        #expect(try await store.searchConversations(query: "paulo").isEmpty)
        #expect(try await store.searchConversations(query: "espresso").map(\.id) == [cafe.id])
    }

    @Test(
        "Punctuation, quotes, and FTS operators in queries never cause SQLite errors",
        arguments: [
            "\"", "\"\"", "'", "\"unbalanced", "AND", "OR NOT", "NEAR(a b)", "*", "a*", "^title", "title:café",
            "-", ")(", "c++", "don't", "   ", "", "a OR b", "NOT", "{title body}: x", "😀", "%_", "\\", "a\" OR \"b", ";DROP TABLE conversations;--"
        ]
    )
    func hostileQueries(query: String) async throws {
        let store = try SQLiteConversationStore.inMemory()
        let saved = conversation("Notes", ["c++ and don't forget the title: AND OR NOT"])
        try await store.save(saved)
        _ = try await store.searchConversations(query: query)
        #expect(try await store.loadConversations().map(\.id) == [saved.id])
    }

    @Test("Query building quotes every word and drops words with nothing searchable")
    func ftsQueryBuilding() {
        #expect(SQLiteConversationStore.ftsQuery(for: "  lisbon  trip ") == "\"lisbon\"* \"trip\"*")
        #expect(SQLiteConversationStore.ftsQuery(for: "say \"hi\"") == "\"say\"* \"\"\"hi\"\"\"*")
        #expect(SQLiteConversationStore.ftsQuery(for: "* - ()") == nil)
        #expect(SQLiteConversationStore.ftsQuery(for: "") == nil)
    }
}
