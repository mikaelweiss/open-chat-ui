import Foundation
import Testing
import OpenChatCore
import OpenChatModels
import OpenChatTransports

@MainActor
@Suite("Background runs")
struct BackgroundRunSessionTests {
    private let background = ChatSessionConfiguration(model: "m", backgroundRuns: true)

    private func session(
        _ transport: MockResumableTransport,
        conversation: ChatConversation = ChatConversation(),
        store: (any ConversationStore)? = nil,
        configuration: ChatSessionConfiguration? = nil,
        capabilities: [any ChatCapability] = []
    ) -> ChatSession {
        ChatSession(
            conversation: conversation,
            transport: transport,
            configuration: configuration ?? background,
            capabilities: CapabilityRegistry(capabilities),
            store: store
        )
    }

    /// A conversation left mid-run: one finished turn, then a partial reply to the second prompt.
    private func interruptedConversation(runID: String = "resp_1", sequence: Int? = 3) -> ChatConversation {
        ChatConversation(
            title: "Trip",
            items: [
                .message(MessageItem(id: "u0", role: .user, text: "Earlier question")),
                .message(MessageItem(id: "a0", role: .assistant, text: "Earlier answer")),
                .message(MessageItem(id: "u1", role: .user, text: "Plan Lisbon")),
                .message(MessageItem(id: "msg_1", role: .assistant, parts: [.text("Day one:")], status: .inProgress))
            ],
            activeRunID: runID,
            lastEventSequence: sequence
        )
    }

    private func texts(_ session: ChatSession) -> [String] {
        session.conversation.messages.map(\.text)
    }

    @Test("A background run saves its run ID as soon as it starts, and detaching keeps the run")
    func runIDPersistedAndDetachKeepsRun() async throws {
        let store = InMemoryConversationStore()
        let transport = MockResumableTransport(sendSteps: [
            .stall([.responseStarted(responseID: "resp_1", model: "m"), .sequence(0), .textDelta(itemID: "msg_1", delta: "Day one:"), .sequence(2), .sequence(1)])
        ])
        let session = session(transport, store: store)
        session.send(.sendMessage(text: "Plan Lisbon"))

        // Saved before the response finishes, so a force-quit right after sending can still re-attach.
        let id = session.conversation.id
        try await eventually { try await store.loadConversation(id: id)?.activeRunID == "resp_1" }
        #expect(try await store.loadConversation(id: id)?.activeRunID == "resp_1")
        #expect(transport.sends.requests.first?.background == true)

        await waitUntil { session.conversation.lastEventSequence == 2 }
        // Sequence numbers only move forward.
        #expect(session.conversation.lastEventSequence == 2)

        session.draft = "Unsent follow-up"
        await session.perform(.detach)

        #expect(session.isGenerating == false)
        #expect(session.lastError == nil)
        #expect(transport.cancelledRunIDs.isEmpty)
        #expect(session.conversation.activeRunID == "resp_1")
        #expect(session.conversation.lastEventSequence == 2)
        #expect(session.conversation.messages.last?.status == .inProgress)
        #expect(session.conversation.messages.last?.text == "Day one:")
        #expect(session.draft == "Unsent follow-up")
        let stored = try #require(try await store.loadConversation(id: id))
        #expect(stored.activeRunID == "resp_1")
        #expect(stored.lastEventSequence == 2)
    }

    @Test("Resuming continues after the last sequence without repeating text or dropping earlier turns")
    func resumeContinuesWithoutDuplicates() async throws {
        let store = InMemoryConversationStore()
        let transport = MockResumableTransport(resumeSteps: [
            .events([
                .textDelta(itemID: "msg_1", delta: " Belém."),
                .sequence(4),
                .completed(responseID: "resp_1", finishReason: .stop),
                .sequence(5)
            ])
        ])
        let session = session(transport, conversation: interruptedConversation(), store: store)

        await session.perform(.resumeIfNeeded)

        #expect(transport.resumeCalls == [.init(runID: "resp_1", afterSequence: 3)])
        #expect(texts(session) == ["Earlier question", "Earlier answer", "Plan Lisbon", "Day one: Belém."])
        #expect(session.conversation.messages.last?.status == .completed)
        #expect(session.conversation.messages.last?.finishReason == .stop)
        #expect(session.conversation.activeRunID == nil)
        #expect(session.conversation.lastEventSequence == nil)
        #expect(session.lastError == nil)
        #expect(try await store.loadConversation(id: session.conversation.id)?.activeRunID == nil)

        // Nothing left to resume.
        await session.perform(.resumeIfNeeded)
        #expect(transport.resumeCalls.count == 1)
    }

    @Test("Stop cancels the run on the server and clears it")
    func stopCancelsServerRun() async throws {
        let store = InMemoryConversationStore()
        let transport = MockResumableTransport(sendSteps: [
            .stall([.responseStarted(responseID: "resp_2", model: "m"), .textDelta(itemID: "msg_1", delta: "Partial"), .sequence(1)])
        ])
        let session = session(transport, store: store)
        session.send(.sendMessage(text: "Long answer please"))
        await waitUntil { session.conversation.lastEventSequence == 1 }

        await session.perform(.stopGeneration)

        #expect(transport.cancelledRunIDs == ["resp_2"])
        #expect(session.conversation.activeRunID == nil)
        #expect(session.conversation.lastEventSequence == nil)
        #expect(session.conversation.messages.last?.status == .incomplete)
        #expect(session.lastError == nil)
        #expect(try await store.loadConversation(id: session.conversation.id)?.activeRunID == nil)
    }

    @Test("Stop also cancels a detached run that isn't streaming here")
    func stopCancelsDetachedRun() async {
        let transport = MockResumableTransport()
        let session = session(transport, conversation: interruptedConversation(runID: "resp_9"))

        await session.perform(.stopGeneration)

        #expect(transport.cancelledRunIDs == ["resp_9"])
        #expect(session.conversation.activeRunID == nil)
        #expect(session.conversation.messages.last?.status == .incomplete)
        #expect(texts(session).prefix(2) == ["Earlier question", "Earlier answer"])
    }

    @Test("A dropped connection keeps the run so it can be resumed")
    func networkDropKeepsRun() async {
        let transport = MockResumableTransport(
            sendSteps: [.eventsThenFailure([.responseStarted(responseID: "resp_3", model: "m"), .textDelta(itemID: "msg_1", delta: "Hello"), .sequence(1)], ChatError(.network))],
            resumeSteps: [.events([.textDelta(itemID: "msg_1", delta: " world"), .sequence(2), .completed(responseID: "resp_3", finishReason: .stop)])]
        )
        let session = session(transport)
        await session.perform(.sendMessage(text: "Hi"))

        #expect(session.lastError?.kind == .network)
        #expect(session.conversation.activeRunID == "resp_3")
        #expect(session.conversation.lastEventSequence == 1)
        #expect(session.conversation.messages.last?.status == .inProgress)

        await session.perform(.resumeIfNeeded)
        #expect(transport.resumeCalls == [.init(runID: "resp_3", afterSequence: 1)])
        #expect(texts(session) == ["Hi", "Hello world"])
        #expect(session.conversation.activeRunID == nil)
        #expect(session.lastError == nil)
    }

    @Test("An expired run is cleared quietly, keeping what already arrived")
    func expiredRunClearsQuietly() async {
        let transport = MockResumableTransport(resumeSteps: [.eventsThenFailure([], ChatError(.notFound, httpStatus: 404))])
        let session = session(transport, conversation: interruptedConversation())

        await session.perform(.resumeIfNeeded)

        #expect(session.lastError == nil)
        #expect(session.conversation.activeRunID == nil)
        #expect(session.conversation.lastEventSequence == nil)
        #expect(texts(session) == ["Earlier question", "Earlier answer", "Plan Lisbon", "Day one:"])
        #expect(session.conversation.messages.last?.status == .incomplete)
    }

    @Test("An expired run is replaced by a newer stored copy when one exists")
    func expiredRunAdoptsStoredCopy() async throws {
        let interrupted = interruptedConversation()
        var finished = interrupted
        finished.activeRunID = nil
        finished.lastEventSequence = nil
        finished.items[3] = .message(MessageItem(id: "msg_1", role: .assistant, text: "Day one: Alfama. Day two: Sintra."))
        let store = InMemoryConversationStore(conversations: [finished])
        let transport = MockResumableTransport(resumeSteps: [.eventsThenFailure([], ChatError(.notFound, httpStatus: 404))])
        let session = session(transport, conversation: interrupted, store: store)

        await session.perform(.resumeIfNeeded)

        #expect(session.lastError == nil)
        #expect(session.conversation == finished)
    }

    @Test("Without background runs, or in Incognito, no run is tracked")
    func backgroundRunsOptIn() async {
        let off = MockResumableTransport(sendSteps: [.events(MockTransport.textReply("Hi", responseID: "resp_a"))])
        let offSession = session(off, configuration: ChatSessionConfiguration(model: "m"))
        await offSession.perform(.sendMessage(text: "Hello"))
        #expect(off.sends.requests.first?.background == false)
        #expect(offSession.conversation.activeRunID == nil)

        let incognito = MockResumableTransport(sendSteps: [.stall([.responseStarted(responseID: "resp_b", model: "m")])])
        let incognitoSession = session(incognito, conversation: ChatConversation(isIncognito: true))
        incognitoSession.send(.sendMessage(text: "Private"))
        await waitUntil { incognitoSession.isGenerating }
        #expect(incognito.sends.requests.first?.background == false)
        await incognitoSession.perform(.detach)
        // Nothing to re-attach to, so detach leaves the stream alone.
        #expect(incognitoSession.isGenerating)
        #expect(incognitoSession.conversation.activeRunID == nil)
        await incognitoSession.perform(.stopGeneration)
        #expect(incognito.cancelledRunIDs.isEmpty)
    }

    @Test("Sending a new message cancels a detached run and settles what it left")
    func newMessageSupersedesDetachedRun() async {
        let transport = MockResumableTransport(sendSteps: [.events(MockTransport.textReply("New answer", responseID: "resp_new"))])
        let session = session(transport, conversation: interruptedConversation(runID: "resp_old"))

        await session.perform(.sendMessage(text: "Never mind"))

        #expect(transport.cancelledRunIDs == ["resp_old"])
        #expect(session.conversation.messages.first { $0.id == "msg_1" }?.status == .incomplete)
        #expect(session.conversation.messages.last?.text == "New answer")
        #expect(session.conversation.activeRunID == nil)
    }

    @Test("Remote approvals stay pending, are forwarded to the server, and resume the run")
    func remoteApprovalForwardedAndResumed() async throws {
        let request = ToolCallItem(id: "apr_1", callID: "apr_1", name: "delete_contact", argumentsJSON: #"{"id":7}"#, origin: .mcp(serverID: "crm"), approval: .pending)
        let result = ToolResultItem(id: "out_1", callID: "apr_1", name: "delete_contact", output: "Deleted")
        let transport = MockResumableTransport(
            sendSteps: [.events([
                .responseStarted(responseID: "resp_4", model: "m"),
                .toolCallCompleted(request),
                .sequence(4),
                .completed(responseID: "resp_4", finishReason: .stop),
                .sequence(5)
            ])],
            resumeSteps: [.events([
                .toolResult(result),
                .toolResult(result),
                .textDelta(itemID: "msg_9", delta: "Done."),
                .sequence(6),
                .completed(responseID: "resp_4", finishReason: .stop)
            ])]
        )
        let session = session(transport)
        await session.perform(.sendMessage(text: "Delete contact 7"))

        // The server asked for approval; the run stays open until it's answered.
        #expect(session.pendingApprovals.map(\.callID) == ["apr_1"])
        #expect(session.conversation.activeRunID == "resp_4")

        await session.perform(.resolveApproval(callID: "apr_1", decision: .allowOnce))

        #expect(transport.approvalCalls == [.init(runID: "resp_4", callID: "apr_1", decision: .allowOnce)])
        #expect(transport.resumeCalls == [.init(runID: "resp_4", afterSequence: 5)])
        #expect(session.conversation.items.compactMap(\.toolCall).first?.approval == .allowedOnce)
        #expect(session.conversation.items.compactMap(\.toolResult).map(\.output) == ["Deleted"])
        #expect(session.conversation.messages.last?.text == "Done.")
        #expect(session.conversation.activeRunID == nil)
        // Only the server ran the tool.
        #expect(transport.sends.requests.count == 1)
    }

    @Test("A failed approval forward puts the call back to pending and shows an error")
    func remoteApprovalFailure() async {
        let request = ToolCallItem(id: "apr_1", callID: "apr_1", name: "delete_contact", argumentsJSON: "{}", origin: .mcp(serverID: "crm"), approval: .pending)
        let transport = MockResumableTransport(
            sendSteps: [.events([.responseStarted(responseID: "resp_5", model: "m"), .toolCallCompleted(request), .completed(responseID: "resp_5", finishReason: .stop)])],
            approvalError: ChatError(.network)
        )
        let session = session(transport)
        await session.perform(.sendMessage(text: "Delete it"))
        await session.perform(.resolveApproval(callID: "apr_1", decision: .decline))

        #expect(session.pendingApprovals.map(\.callID) == ["apr_1"])
        #expect(session.lastError?.kind == .network)
        #expect(transport.resumeCalls.isEmpty)
    }

    @Test("A client call the server already answered never runs on the device")
    func serverAnsweredClientCallSkipped() async {
        let log = ExecutionLog()
        let capability = TestCapability(id: "weather", toolNames: ["get_weather"], defaultApprovalPolicy: .ask, log: log)
        let transport = MockResumableTransport(sendSteps: [.events([
            .responseStarted(responseID: "resp_6", model: "m"),
            .toolCallCompleted(ToolCallItem(id: "fc_1", callID: "call_1", name: "get_weather", argumentsJSON: "{}")),
            .toolResult(ToolResultItem(callID: "call_1", name: "get_weather", output: #"{"temp":18}"#)),
            .completed(responseID: "resp_6", finishReason: .toolCalls)
        ])])
        let session = session(transport, capabilities: [capability])

        await session.perform(.sendMessage(text: "Weather?"))

        #expect(log.tools.isEmpty)
        #expect(session.pendingApprovals.isEmpty)
        #expect(transport.sends.requests.count == 1)
        #expect(session.conversation.items.compactMap(\.toolResult).count == 1)
    }

    @Test("Syncing from a newer copy keeps the unsent draft and is ignored for other chats")
    func syncPreservesDraft() async {
        let original = ChatConversation(title: "Old", items: [.message(MessageItem(role: .user, text: "a"))])
        let session = session(MockResumableTransport(), conversation: original)
        session.draft = "Half-written question"
        let observed = ObservedConversations()
        session.onConversationChange = { observed.values.append($0) }

        var updated = original
        updated.title = "New"
        updated.items.append(.message(MessageItem(role: .assistant, text: "b")))
        session.sync(from: updated)

        #expect(session.conversation == updated)
        #expect(session.draft == "Half-written question")
        #expect(observed.values == [updated])

        session.sync(from: ChatConversation(title: "Someone else"))
        #expect(session.conversation == updated)
    }
}

@MainActor
private final class ObservedConversations {
    var values: [ChatConversation] = []
}

@MainActor
@Suite("ChatWorkspace refresh and deep links")
struct WorkspaceRefreshTests {
    private func makeWorkspace(store: any ConversationStore, transport: MockResumableTransport = MockResumableTransport()) -> ChatWorkspace {
        ChatWorkspace(store: store) { conversation in
            ChatSession(conversation: conversation, transport: transport, configuration: ChatSessionConfiguration(model: "m", backgroundRuns: true), store: store)
        }
    }

    @Test("Refresh picks up outside changes, syncs the open chat, and keeps its draft")
    func refreshReloads() async throws {
        let first = ChatConversation(title: "First", items: [.message(MessageItem(role: .user, text: "a"))], createdAt: Date(timeIntervalSince1970: 100))
        let store = InMemoryConversationStore(conversations: [first])
        let workspace = makeWorkspace(store: store)
        await workspace.load()
        await workspace.perform(.selectSession(first.id))
        let session = try #require(workspace.activeSession)
        session.draft = "Draft"

        // A server sync finishes the open chat and adds an unread one.
        var finished = first
        finished.items.append(.message(MessageItem(role: .assistant, text: "Finished elsewhere")))
        finished.updatedAt = Date(timeIntervalSince1970: 300)
        let arrived = ChatConversation(title: "Arrived", items: [.message(MessageItem(role: .user, text: "b"))], createdAt: Date(timeIntervalSince1970: 200), isUnread: true)
        try await store.save(finished)
        try await store.save(arrived)

        await workspace.perform(.refresh)

        #expect(workspace.recentConversations.map(\.title) == ["First", "Arrived"])
        #expect(workspace.conversations.first { $0.id == arrived.id }?.isUnread == true)
        #expect(workspace.activeSession === session)
        #expect(session.conversation.messages.last?.text == "Finished elsewhere")
        #expect(session.draft == "Draft")
    }

    @Test("Refresh re-attaches the open chat's background run")
    func refreshResumes() async throws {
        let running = ChatConversation(
            title: "Running",
            items: [.message(MessageItem(role: .user, text: "Go")), .message(MessageItem(id: "msg_1", role: .assistant, parts: [.text("Step 1")], status: .inProgress))],
            activeRunID: "resp_7",
            lastEventSequence: 2
        )
        let store = InMemoryConversationStore(conversations: [running])
        let transport = MockResumableTransport(resumeSteps: [.events([.textDelta(itemID: "msg_1", delta: ", step 2"), .completed(responseID: "resp_7", finishReason: .stop)])])
        let workspace = makeWorkspace(store: store, transport: transport)
        await workspace.load()
        await workspace.perform(.selectSession(running.id))

        await workspace.refresh()

        #expect(transport.resumeCalls == [.init(runID: "resp_7", afterSequence: 2)])
        #expect(workspace.activeSession?.conversation.messages.last?.text == "Step 1, step 2")
        #expect(workspace.conversations.first?.activeRunID == nil)
        #expect(try await store.loadConversation(id: running.id)?.activeRunID == nil)
    }

    @Test("Opening a chat from a notification leaves Incognito, selects it, marks it read, and resumes")
    func openConversationFromPush() async throws {
        let store = InMemoryConversationStore()
        let transport = MockResumableTransport(resumeSteps: [.events([.textDelta(itemID: "msg_1", delta: " done."), .completed(responseID: "resp_8", finishReason: .stop)])])
        let workspace = makeWorkspace(store: store, transport: transport)
        await workspace.load()
        await workspace.perform(.enterIncognito)

        // Written after launch, for example by a background sync, so the workspace hasn't seen it.
        let finished = ChatConversation(
            title: "Report",
            items: [.message(MessageItem(role: .user, text: "Write it")), .message(MessageItem(id: "msg_1", role: .assistant, parts: [.text("Almost")], status: .inProgress))],
            isUnread: true,
            activeRunID: "resp_8"
        )
        try await store.save(finished)

        await workspace.perform(.openConversation(finished.id))

        #expect(workspace.isIncognito == false)
        #expect(workspace.selectedConversationID == finished.id)
        #expect(workspace.activeSession?.conversation.id == finished.id)
        #expect(workspace.conversations.first { $0.id == finished.id }?.isUnread == false)
        #expect(workspace.activeSession?.conversation.isUnread == false)
        #expect(transport.resumeCalls == [.init(runID: "resp_8", afterSequence: nil)])
        #expect(workspace.activeSession?.conversation.messages.last?.text == "Almost done.")
        let stored = try #require(try await store.loadConversation(id: finished.id))
        #expect(stored.isUnread == false)
        #expect(stored.activeRunID == nil)

        // Unknown IDs change nothing.
        await workspace.openConversation(id: UUID())
        #expect(workspace.selectedConversationID == finished.id)
    }

    @Test("Detaching the active session keeps its run for later")
    func detachActiveSession() async throws {
        let store = InMemoryConversationStore()
        let transport = MockResumableTransport(sendSteps: [.stall([.responseStarted(responseID: "resp_10", model: "m"), .sequence(0)])])
        let workspace = makeWorkspace(store: store, transport: transport)
        await workspace.perform(.newSession())
        let session = try #require(workspace.activeSession)
        session.send(.sendMessage(text: "Think hard"))
        await waitUntil { session.conversation.lastEventSequence == 0 }

        await workspace.detachActiveSession()

        #expect(session.isGenerating == false)
        #expect(transport.cancelledRunIDs.isEmpty)
        #expect(try await store.loadConversation(id: session.conversation.id)?.activeRunID == "resp_10")
    }

    @Test("Search uses the store's full-text index for chats not loaded in memory")
    func searchUsesStore() async throws {
        let store = try SQLiteConversationStore.inMemory()
        let workspace = makeWorkspace(store: store)
        await workspace.load()
        let late = ChatConversation(title: "Café notes", items: [.message(MessageItem(role: .user, text: "espresso"))])
        try await store.save(late)

        await workspace.perform(.searchSessions("cafe"))
        #expect(workspace.searchResults.map(\.id) == [late.id])

        await workspace.perform(.searchSessions("\"OR NEAR("))
        #expect(workspace.searchResults.isEmpty)
        #expect(workspace.lastError == nil)
    }
}
