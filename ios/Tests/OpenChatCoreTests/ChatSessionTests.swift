import Foundation
import Testing
import OpenChatCore
import OpenChatModels
import OpenChatTransports

@MainActor
@Suite("ChatSession")
struct ChatSessionTests {
    @Test("Sending a message appends the user and assistant items, titles the chat, and saves it")
    func sendMessage() async throws {
        let store = InMemoryConversationStore()
        let (session, transport) = makeSession(steps: [.events(MockTransport.textReply("Hello there."))], store: store)

        await session.perform(.sendMessage(text: "  Plan a trip to Lisbon  "))

        let messages = session.conversation.messages
        #expect(messages.map(\.role) == [.user, .assistant])
        #expect(messages[0].text == "Plan a trip to Lisbon")
        #expect(messages[1].text == "Hello there.")
        #expect(messages[1].status == .completed)
        #expect(messages[1].finishReason == .stop)
        #expect(session.conversation.title == "Plan a trip to Lisbon")
        #expect(session.isGenerating == false)
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].model == "test-model")

        let saved = try await store.loadConversations()
        #expect(saved.first?.messages.count == 2)
    }

    @Test("Blank messages are ignored")
    func blankMessageIgnored() async {
        let (session, transport) = makeSession(steps: [])
        await session.perform(.sendMessage(text: "   \n "))
        #expect(session.conversation.items.isEmpty)
        #expect(transport.requests.isEmpty)
    }

    @Test("Instructions combine base, project, and enabled skills only")
    func instructionsCombine() async {
        let configuration = ChatSessionConfiguration(
            model: "m",
            baseInstructions: "Be brief.",
            projectInstructions: "Project: garden.",
            skills: [
                ChatSkill(id: "a", name: "A", summary: "", instructions: "Use metric.", isEnabled: true),
                ChatSkill(id: "b", name: "B", summary: "", instructions: "Disabled skill.", isEnabled: false)
            ]
        )
        let (session, transport) = makeSession(steps: [], configuration: configuration)
        await session.perform(.sendMessage(text: "Hi"))
        #expect(transport.requests.first?.instructions == "Be brief.\n\nProject: garden.\n\nUse metric.")
    }

    @Test("Enabling a skill adds its instructions to the next request; unknown skills are ignored")
    func setSkillEnabled() async {
        let configuration = ChatSessionConfiguration(
            model: "m",
            skills: [ChatSkill(id: "research", name: "Deep research", summary: "", instructions: "Cite sources.")]
        )
        let (session, transport) = makeSession(steps: [], configuration: configuration)

        await session.perform(.setSkillEnabled(id: "missing", enabled: true))
        await session.perform(.setSkillEnabled(id: "research", enabled: true))
        await session.perform(.sendMessage(text: "Hi"))
        await session.perform(.setSkillEnabled(id: "research", enabled: false))
        await session.perform(.sendMessage(text: "Again"))

        #expect(transport.requests.map(\.instructions) == ["Cite sources.", nil])
        #expect(session.configuration.skills.map(\.id) == ["research"])
    }

    @Test("Multi-step tool loop runs two tool rounds, then the final answer")
    func multiStepToolLoop() async {
        let log = ExecutionLog()
        let capability = TestCapability(id: "search", toolNames: ["search", "fetch"], defaultApprovalPolicy: .alwaysAllow, log: log)
        let (session, transport) = makeSession(
            steps: [
                .events(MockTransport.toolCallReply([(name: "search", arguments: #"{"q":"tides"}"#)])),
                .events(MockTransport.toolCallReply([(name: "fetch", arguments: #"{"id":1}"#)])),
                .events(MockTransport.textReply("High tide is at 6 PM."))
            ],
            capabilities: [capability]
        )

        await session.perform(.sendMessage(text: "When is high tide?"))

        #expect(log.tools == ["search", "fetch"])
        #expect(transport.requests.count == 3)
        let secondRequestResults = transport.requests[1].items.compactMap(\.toolResult)
        #expect(secondRequestResults.map(\.name) == ["search"])
        #expect(secondRequestResults.first?.output.contains(#""ok":true"#) == true)
        let thirdRequestResults = transport.requests[2].items.compactMap(\.toolResult)
        #expect(thirdRequestResults.map(\.name) == ["search", "fetch"])
        #expect(session.conversation.messages.last?.text == "High tide is at 6 PM.")
        #expect(transport.requests.allSatisfy { $0.tools.map(\.name) == ["search", "fetch"] })
    }

    @Test("The tool loop stops after the configured number of rounds")
    func toolLoopLimit() async {
        let log = ExecutionLog()
        let capability = TestCapability(id: "loop", toolNames: ["again"], defaultApprovalPolicy: .alwaysAllow, log: log)
        let steps = (0..<5).map { _ in MockTransport.Step.events(MockTransport.toolCallReply([(name: "again", arguments: "{}")])) }
        let (session, transport) = makeSession(
            steps: steps,
            capabilities: [capability],
            configuration: ChatSessionConfiguration(model: "m", maxToolIterations: 2)
        )

        await session.perform(.sendMessage(text: "Loop"))

        #expect(log.tools.count == 2)
        #expect(transport.requests.count == 3)
        #expect(session.isGenerating == false)
        // Every call must have a result so the next request is valid.
        let calls = Set(session.conversation.items.compactMap { $0.toolCall?.callID })
        let results = Set(session.conversation.items.compactMap { $0.toolResult?.callID })
        #expect(calls == results)
    }

    @Test("Ask policy suspends the turn until Allow once")
    func allowOnce() async {
        let log = ExecutionLog()
        let capability = TestCapability(id: "reminders", toolNames: ["create_reminder"], defaultApprovalPolicy: .ask, log: log)
        let (session, transport) = makeSession(
            steps: [
                .events(MockTransport.toolCallReply([(name: "create_reminder", arguments: #"{"title":"Call mom"}"#)])),
                .events(MockTransport.textReply("Done.")),
                .events(MockTransport.toolCallReply([(name: "create_reminder", arguments: #"{"title":"Water plants"}"#)]))
            ],
            capabilities: [capability]
        )

        await session.perform(.sendMessage(text: "Remind me to call mom"))

        #expect(session.isGenerating == false)
        #expect(session.pendingApprovals.count == 1)
        #expect(session.pendingApprovals.first?.approvalSummary == "Run create_reminder")
        #expect(session.pendingApprovals.first?.capabilityID == "reminders")
        #expect(log.tools.isEmpty)
        #expect(transport.requests.count == 1)

        let callID = session.pendingApprovals[0].callID
        await session.perform(.resolveApproval(callID: callID, decision: .allowOnce))

        #expect(log.tools == ["create_reminder"])
        #expect(session.pendingApprovals.isEmpty)
        #expect(session.conversation.items.compactMap(\.toolCall).first?.approval == .allowedOnce)
        #expect(session.conversation.messages.last?.text == "Done.")

        // Allow once doesn't carry over to the next call.
        await session.perform(.sendMessage(text: "And to water plants"))
        #expect(session.pendingApprovals.count == 1)
        #expect(log.tools.count == 1)
    }

    @Test("Always allow runs the call and later calls to the same tool without asking")
    func allowAlways() async {
        let log = ExecutionLog()
        let capability = TestCapability(id: "calendar", toolNames: ["add_event"], defaultApprovalPolicy: .ask, log: log)
        let (session, _) = makeSession(
            steps: [
                .events(MockTransport.toolCallReply([(name: "add_event", arguments: #"{"n":1}"#)])),
                .events(MockTransport.textReply("Added.")),
                .events(MockTransport.toolCallReply([(name: "add_event", arguments: #"{"n":2}"#)])),
                .events(MockTransport.textReply("Added again."))
            ],
            capabilities: [capability]
        )

        await session.perform(.sendMessage(text: "Add lunch"))
        let callID = session.pendingApprovals[0].callID
        await session.perform(.resolveApproval(callID: callID, decision: .allowAlways))
        #expect(session.alwaysAllowedTools == ["add_event"])

        await session.perform(.sendMessage(text: "Add dinner"))
        #expect(session.pendingApprovals.isEmpty)
        #expect(log.tools == ["add_event", "add_event"])
        #expect(session.conversation.items.compactMap(\.toolCall).last?.approval == .allowedAlways)
        #expect(session.conversation.messages.last?.text == "Added again.")
    }

    @Test("Declining sends a refusal back to the model and appends its reply")
    func declineRoundTrip() async throws {
        let log = ExecutionLog()
        let capability = TestCapability(id: "location", toolNames: ["get_location"], defaultApprovalPolicy: .ask, log: log)
        let (session, transport) = makeSession(
            steps: [
                .events(MockTransport.toolCallReply([(name: "get_location", arguments: "{}")])),
                .events(MockTransport.textReply("No problem. Which city are you in?"))
            ],
            capabilities: [capability]
        )

        await session.perform(.sendMessage(text: "Weather near me?"))
        let callID = session.pendingApprovals[0].callID
        await session.perform(.resolveApproval(callID: callID, decision: .decline))

        #expect(log.tools.isEmpty)
        #expect(session.conversation.items.compactMap(\.toolCall).first?.approval == .declined)
        let refusal = try #require(transport.requests.last?.items.compactMap(\.toolResult).first)
        #expect(refusal.callID == callID)
        #expect(refusal.isError)
        #expect(JSONValue.parse(refusal.output)?["error"]?.stringValue == "declined")
        #expect(session.conversation.messages.last?.text == "No problem. Which city are you in?")
        #expect(session.lastError == nil)
    }

    @Test("Never policy blocks the call without asking or running it")
    func neverBlocks() async throws {
        let log = ExecutionLog()
        let capability = TestCapability(id: "health", toolNames: ["read_steps"], defaultApprovalPolicy: .never, log: log)
        let (session, transport) = makeSession(
            steps: [
                .events(MockTransport.toolCallReply([(name: "read_steps", arguments: "{}")])),
                .events(MockTransport.textReply("I can't read that."))
            ],
            capabilities: [capability]
        )

        await session.perform(.sendMessage(text: "Steps today?"))

        #expect(session.pendingApprovals.isEmpty)
        #expect(log.tools.isEmpty)
        #expect(session.conversation.items.compactMap(\.toolCall).first?.approval == .blocked)
        let result = try #require(transport.requests.last?.items.compactMap(\.toolResult).first)
        #expect(JSONValue.parse(result.output)?["error"]?.stringValue == "blocked")
    }

    @Test("Per-tool policy override beats the capability default")
    func policyOverride() async {
        let log = ExecutionLog()
        var registry = CapabilityRegistry([TestCapability(id: "x", toolNames: ["t"], defaultApprovalPolicy: .alwaysAllow, log: log)])
        registry.setPolicy(.ask, forTool: "t")
        #expect(registry.policy(forTool: "t") == .ask)
        registry.setPolicy(nil, forTool: "t")
        #expect(registry.policy(forTool: "t") == .alwaysAllow)
        #expect(registry.policy(forTool: "unknown") == .ask)
    }

    @Test("Unknown tools get an error result instead of crashing the loop")
    func unknownTool() async throws {
        let (session, transport) = makeSession(steps: [
            .events(MockTransport.toolCallReply([(name: "missing_tool", arguments: "{}")])),
            .events(MockTransport.textReply("Sorry."))
        ])
        // Unknown tools have no capability, so the default policy is "ask".
        await session.perform(.sendMessage(text: "Go"))
        let callID = try #require(session.pendingApprovals.first?.callID)
        await session.perform(.resolveApproval(callID: callID, decision: .allowOnce))
        let result = try #require(transport.requests.last?.items.compactMap(\.toolResult).first)
        #expect(result.isError)
        #expect(JSONValue.parse(result.output)?["error"]?.stringValue == "unknown_tool")
    }

    @Test("Tool artifacts are appended and listed in activity, newest first")
    func artifactsInActivity() async {
        let log = ExecutionLog()
        let capability = TestCapability(id: "files", toolNames: ["export"], defaultApprovalPolicy: .alwaysAllow, log: log, artifactTitle: "Export")
        let (session, _) = makeSession(
            steps: [
                .events(MockTransport.toolCallReply([(name: "export", arguments: "{}")])),
                .events(MockTransport.textReply("Here is your file."))
            ],
            capabilities: [capability]
        )
        await session.perform(.sendMessage(text: "Export"))
        #expect(session.activityItems.map(\.title) == ["Export"])
        #expect(session.files.count == 1)
        let result = session.conversation.items.compactMap(\.toolResult).first
        #expect(result?.artifactIDs == session.activityItems.map(\.id))
    }

    @Test("Disabled capabilities' tools are stripped from requests")
    func disabledToolsStripped() async {
        let log = ExecutionLog()
        let (session, transport) = makeSession(
            steps: [],
            capabilities: [
                TestCapability(id: "on", toolNames: ["on_tool"], defaultApprovalPolicy: .alwaysAllow, log: log),
                TestCapability(id: "off", toolNames: ["off_tool"], defaultApprovalPolicy: .alwaysAllow, log: log)
            ]
        )
        session.capabilities.setEnabled("off", false)
        #expect(session.capabilities.capability(forTool: "off_tool") == nil)

        await session.perform(.sendMessage(text: "Hi"))
        #expect(transport.requests.first?.tools.map(\.name) == ["on_tool"])
    }

    @Test("Stop keeps the partial answer as incomplete and shows no error")
    func stopGeneration() async {
        let partial: [ChatStreamEvent] = [
            .responseStarted(responseID: nil, model: "m"),
            .textDelta(itemID: "msg_1", delta: "Partial ")
        ]
        let (session, _) = makeSession(steps: [.stall(partial)])

        session.send(.sendMessage(text: "Write an essay"))
        await waitUntil { session.conversation.messages.last?.text == "Partial " }
        #expect(session.isGenerating)

        await session.perform(.stopGeneration)
        await waitUntil { !session.isGenerating }

        #expect(session.isGenerating == false)
        #expect(session.lastError == nil)
        let last = session.conversation.messages.last
        #expect(last?.role == .assistant)
        #expect(last?.text == "Partial ")
        #expect(last?.status == .incomplete)
    }

    @Test("Stopping before any text arrives leaves no empty assistant bubble")
    func stopBeforeText() async {
        let (session, _) = makeSession(steps: [.stall([.responseStarted(responseID: nil, model: "m")])])
        session.send(.sendMessage(text: "Hi"))
        await waitUntil { session.isGenerating }
        await session.perform(.stopGeneration)
        await waitUntil { !session.isGenerating }
        #expect(session.conversation.messages.map(\.role) == [.user])
    }

    @Test("Regenerate replaces everything after the last user message")
    func regenerate() async {
        let (session, transport) = makeSession(steps: [
            .events(MockTransport.textReply("First answer.")),
            .events(MockTransport.textReply("Second answer."))
        ])
        await session.perform(.sendMessage(text: "Question"))
        await session.perform(.regenerate)

        #expect(session.conversation.messages.map(\.text) == ["Question", "Second answer."])
        #expect(transport.requests.count == 2)
        #expect(transport.requests[1].items.count == 1)
    }

    @Test("Edit and resend replaces the text and drops later items")
    func editAndResend() async throws {
        let (session, transport) = makeSession(steps: [
            .events(MockTransport.textReply("About cats.")),
            .events(MockTransport.textReply("About dogs."))
        ])
        await session.perform(.sendMessage(text: "Tell me about cats"))
        let userID = try #require(session.conversation.messages.first?.id)
        await session.perform(.editAndResend(messageID: userID, text: "Tell me about dogs"))

        #expect(session.conversation.messages.map(\.text) == ["Tell me about dogs", "About dogs."])
        #expect(transport.requests.last?.items.compactMap(\.message).map(\.text) == ["Tell me about dogs"])
    }

    @Test("Failures set a plain-language error and keep partial text")
    func failureSetsError() async throws {
        let (session, _) = makeSession(steps: [
            .eventsThenFailure([.textDelta(itemID: "m1", delta: "Half")], ChatError.http(status: 429, body: "{\"error\":\"rate\"}"))
        ])
        await session.perform(.sendMessage(text: "Hi"))

        let error = try #require(session.lastError)
        #expect(error.kind == .rateLimited)
        #expect(!error.userMessage.contains("429"))
        #expect(session.conversation.messages.last?.text == "Half")
        #expect(session.conversation.messages.last?.status == .incomplete)

        await session.perform(.dismissError)
        #expect(session.lastError == nil)
    }

    @Test("Reasoning with nothing to show never appears in visible items")
    func emptyReasoningHidden() async {
        let events: [ChatStreamEvent] = [
            .responseStarted(responseID: nil, model: "m"),
            // Whitespace-only summary and no encrypted content: dropped entirely.
            .reasoningSummaryDelta(itemID: "rs_empty", delta: "  \n"),
            .reasoningCompleted(ReasoningItem(id: "rs_empty")),
            // No visible text but encrypted content: kept for round-trip, hidden from the UI.
            .reasoningCompleted(ReasoningItem(id: "rs_secret", encryptedContent: "opaque")),
            // Visible summary: shown.
            .reasoningSummaryDelta(itemID: "rs_shown", delta: "Comparing options"),
            .reasoningCompleted(ReasoningItem(id: "rs_shown")),
            .textDelta(itemID: "msg", delta: "Answer"),
            .completed(responseID: nil, finishReason: .stop)
        ]
        let (session, transport) = makeSession(steps: [.events(events), .events(MockTransport.textReply("Next"))])
        await session.perform(.sendMessage(text: "Think"))

        let reasoningIDs = session.conversation.items.compactMap(\.reasoning).map(\.id)
        #expect(reasoningIDs == ["rs_secret", "rs_shown"])
        let visibleReasoning = session.visibleItems.compactMap(\.reasoning)
        #expect(visibleReasoning.map(\.id) == ["rs_shown"])
        #expect(visibleReasoning.allSatisfy { $0.hasVisibleContent })
        #expect(session.conversation.items.compactMap(\.reasoning).first { $0.id == "rs_shown" }?.summaryText == "Comparing options")

        await session.perform(.sendMessage(text: "More"))
        let resent = transport.requests[1].items.compactMap(\.reasoning)
        #expect(resent.first { $0.id == "rs_secret" }?.encryptedContent == "opaque")
    }

    @Test("Stateful history sends only new items with the previous response ID")
    func statefulHistory() async {
        let configuration = ChatSessionConfiguration(model: "m", historyMode: .statefulPreviousResponseID)
        let (session, transport) = makeSession(
            steps: [
                .events(MockTransport.textReply("One", responseID: "resp_1")),
                .events(MockTransport.textReply("Two", responseID: "resp_2"))
            ],
            configuration: configuration
        )
        await session.perform(.sendMessage(text: "First"))
        await session.perform(.sendMessage(text: "Second"))

        #expect(transport.requests[0].previousResponseID == nil)
        #expect(transport.requests[0].items.count == 1)
        #expect(transport.requests[1].previousResponseID == "resp_1")
        #expect(transport.requests[1].items.compactMap(\.message).map(\.text) == ["Second"])
        #expect(session.conversation.previousResponseID == "resp_2")
    }

    @Test("Usage and citations attach to the assistant message")
    func usageAndCitations() async {
        let citation = Citation(id: "c1", title: "Source", url: URL(string: "https://example.com"))
        let events: [ChatStreamEvent] = [
            .textDelta(itemID: "m", delta: "Fact."),
            .citation(itemID: "m", citation),
            .usage(TokenUsage(inputTokens: 10, outputTokens: 5)),
            .completed(responseID: nil, finishReason: .stop)
        ]
        let (session, _) = makeSession(steps: [.events(events)])
        await session.perform(.sendMessage(text: "Cite"))
        let message = session.conversation.messages.last
        #expect(message?.citations == [citation])
        #expect(message?.usage?.totalTokens == 15)
    }

    @Test("Feedback, model, and reasoning effort commands update state")
    func metadataCommands() async throws {
        let (session, _) = makeSession(steps: [])
        await session.perform(.sendMessage(text: "Hi"))
        let assistantID = try #require(session.conversation.messages.last?.id)
        await session.perform(.setFeedback(messageID: assistantID, .positive))
        await session.perform(.setModel("other-model"))
        await session.perform(.setReasoningEffort(.high))
        #expect(session.conversation.messages.last?.feedback == .positive)
        #expect(session.configuration.model == "other-model")
        #expect(session.conversation.modelID == "other-model")
        #expect(session.configuration.reasoningEffort == .high)
    }

    @Test("Incognito sessions never write to the store")
    func incognitoSessionNotPersisted() async throws {
        let store = InMemoryConversationStore()
        let (session, _) = makeSession(steps: [], store: store, conversation: ChatConversation(isIncognito: true))
        await session.perform(.sendMessage(text: "Secret question"))
        #expect(session.conversation.messages.count == 2)
        #expect(try await store.loadConversations().isEmpty)
    }

    @Test("Search is case- and diacritic-insensitive and counts matches")
    func search() async throws {
        let (session, _) = makeSession(steps: [.events(MockTransport.textReply("Café culture. More CAFE talk and cafe ideas."))])
        await session.perform(.sendMessage(text: "Tell me about cafes"))

        let matches = session.search("café")
        #expect(matches.count == 2)
        let assistant = try #require(matches.first { $0.role == .assistant })
        #expect(assistant.matchCount == 3)
        #expect(assistant.snippet.localizedCaseInsensitiveContains("Café"))
        #expect(session.search("   ").isEmpty)
        #expect(session.search("zebra").isEmpty)
    }

    @Test("Outline lists each prompt and the headings in answers")
    func outline() async {
        let reply = "# Overview\nIntro\n\n## Step **one**\nText\n\n```\n# not a heading\n```"
        let (session, _) = makeSession(steps: [.events(MockTransport.textReply(reply))])
        await session.perform(.sendMessage(text: "Explain it"))

        let outline = session.outline
        #expect(outline.map(\.title) == ["Explain it", "Overview", "Step one"])
        #expect(outline.map(\.kind) == [.turn, .heading(level: 1), .heading(level: 2)])
        #expect(Set(outline.map(\.id)).count == outline.count)
    }

    @Test("Renaming an artifact changes its title and ignores blank names")
    func renameArtifact() async throws {
        let artifact = ArtifactItem(id: "art", kind: .artifact, title: "Draft", mimeType: "text/markdown", storage: .inline("# Hi"))
        let session = ChatSession(
            conversation: ChatConversation(items: [.artifact(artifact)]),
            transport: MockTransport(),
            configuration: ChatSessionConfiguration(model: "m")
        )
        await session.perform(.renameArtifact(id: "art", title: "  Final plan  "))
        #expect(session.conversation.items.compactMap(\.artifact).first?.title == "Final plan")
        await session.perform(.renameArtifact(id: "art", title: "   "))
        #expect(session.conversation.items.compactMap(\.artifact).first?.title == "Final plan")
    }

    @Test("A reasoning item's provider copy survives into the conversation")
    func keepsProviderReasoningItem() async throws {
        let item: JSONValue = ["id": "rs_1", "type": "reasoning", "signature": "sig"]
        let transport = MockTransport(steps: [.events([
            .responseStarted(responseID: nil, model: "m"),
            .reasoningTextDelta(itemID: "rs_1", delta: "Thinking."),
            .reasoningCompleted(ReasoningItem(id: "rs_1", content: "Thinking.", providerItem: item)),
            .textDelta(itemID: "msg_1", delta: "Done."),
            .completed(responseID: nil, finishReason: .stop)
        ])])
        let session = ChatSession(conversation: ChatConversation(), transport: transport, configuration: ChatSessionConfiguration(model: "m"))
        await session.perform(.sendMessage(text: "Hi"))
        #expect(session.conversation.items.compactMap(\.reasoning).first?.providerItem == item)
    }
}
