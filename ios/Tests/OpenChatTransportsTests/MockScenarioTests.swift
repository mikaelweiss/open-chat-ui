import Foundation
import Testing
import OpenChatModels
@testable import OpenChatTransports

@Suite("Mock scenarios")
struct MockScenarioTests {
    @Test func rawValuesMatchHarnessLaunchArguments() {
        #expect(MockScenario.allCases.map(\.rawValue) == [
            "empty", "incognito", "active-thread", "camera-drawer", "photos-drawer",
            "all-cards", "tool-approval", "artifacts-and-files", "workspace-shell"
        ])
    }

    @Test(arguments: MockScenario.allCases)
    func fixturesAreDeterministicAndConsistent(_ scenario: MockScenario) {
        let conversations = scenario.seedConversations
        #expect(conversations == scenario.seedConversations)
        #expect(scenario.seedProjects == scenario.seedProjects)
        #expect(Set(conversations.map(\.id)).count == conversations.count)
        for conversation in conversations {
            let ids = conversation.items.map(\.id)
            #expect(Set(ids).count == ids.count, "duplicate item IDs in \(conversation.title)")
            #expect(conversation.isIncognito == scenario.isIncognito)
            #expect(conversation.updatedAt >= conversation.createdAt)
            if let projectID = conversation.projectID {
                #expect(scenario.seedProjects.contains { $0.id == projectID })
            }
            // Every tool result answers a call in the same conversation.
            let callIDs = Set(conversation.items.compactMap { $0.toolCall?.callID })
            for result in conversation.items.compactMap(\.toolResult) {
                #expect(callIDs.contains(result.callID))
            }
        }
        if let selected = scenario.selectedConversationID {
            #expect(conversations.contains { $0.id == selected })
        }
    }

    @Test(arguments: MockScenario.allCases)
    func scriptedReplyStreamsToCompletion(_ scenario: MockScenario) async throws {
        let transport = MockTransport(scenario: scenario)
        let events = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "mock", items: [])))
        #expect(events.contains { if case .completed = $0 { return true } else { return false } })
        #expect(transport.requests.count == 1)
    }

    @Test func chromeFlags() {
        #expect(MockScenario.workspaceShell.isSidebarOpen)
        #expect(MockScenario.cameraDrawer.openDrawer == .camera)
        #expect(MockScenario.photosDrawer.openDrawer == .photos)
        #expect(MockScenario.photosDrawer.draftAttachments.count == 2)
        #expect(MockScenario.photosDrawer.draftAttachments.allSatisfy { $0.kind == .image && ($0.data?.isEmpty == false) })
        #expect(MockScenario.allCases.filter(\.isIncognito) == [.incognito])
    }

    @Test func allCardsOpensWithChartMapAndRecipe() throws {
        // The thread opens at the top, so these are the cards a first look at the showcase sees.
        let artifacts = try #require(MockScenario.allCards.seedConversations.first).items.compactMap(\.artifact)
        #expect(artifacts.prefix(3).map(\.capabilityID) == [CapabilityID.chart, CapabilityID.map, CapabilityID.recipe])
    }

    @Test func allCardsPayloadsDecodeIntoTheirModels() throws {
        let artifacts = try #require(MockScenario.allCards.seedConversations.first).items.compactMap(\.artifact)
        func decode<T: Decodable>(_ type: T.Type, _ capabilityID: String) throws -> T {
            let artifact = try #require(artifacts.first { $0.capabilityID == capabilityID }, "missing \(capabilityID)")
            let payload = try #require(artifact.payload)
            return try JSONDecoder().decode(T.self, from: Data(payload.jsonString().utf8))
        }
        #expect(try decode(ChartPayload.self, CapabilityID.chart).series.first?.points.count == 6)
        #expect(try decode(MapPayload.self, CapabilityID.map).pins.allSatisfy(\.coordinate.isValid))
        #expect(try decode(PlaceListPayload.self, CapabilityID.placeList).places.count == 2)
        #expect(try decode(ImageCarouselPayload.self, CapabilityID.imageCarousel).images.count == 2)
        #expect(try decode(WeatherPayload.self, CapabilityID.weather).hourly.count == 6)
        let recipe = try decode(RecipePayload.self, CapabilityID.recipe)
        #expect(recipe.servings == 4)
        #expect(recipe.ingredients.contains { $0.unit?.system == .us } && recipe.ingredients.contains { $0.unit?.system == .metric })
        let quiz = try decode(QuizPayload.self, CapabilityID.quiz)
        #expect(!quiz.flashcards.isEmpty)
        #expect(quiz.questions.allSatisfy { $0.choices.indices.contains($0.correctIndex) })
        #expect(try decode(StepCardPayload.self, CapabilityID.stepCards).steps.count == 3)
        #expect(try decode(LinkPreviewPayload.self, CapabilityID.linkPreview).domain == "example.com")
        #expect(try decode(MessageDraftPayload.self, CapabilityID.messageDraft).channel == .email)
        #expect(try decode(TranslationPayload.self, CapabilityID.translation).targetLanguage == "Portuguese")
        #expect(try decode(SportsPayload.self, CapabilityID.sports).games.count == 2)
        #expect(try decode(ProductCardPayload.self, CapabilityID.productCard).layout == .comparison)
        #expect(artifacts.count == 13)
        #expect(artifacts.allSatisfy { $0.kind == .inlineWidget })
    }

    @Test func activeThreadCoversRichContent() throws {
        let conversation = try #require(MockScenario.activeThread.seedConversations.first)
        let reply = try #require(conversation.messages.last?.text)
        #expect(reply.contains("| :--- |"))
        #expect(reply.contains("```swift"))
        #expect(reply.contains("$$"))
        #expect(reply.contains("$O(n^2)$"))
        let reasoning = try #require(conversation.items.compactMap(\.reasoning).first)
        #expect(reasoning.hasVisibleContent)
    }

    @Test func toolApprovalHasOnePendingAndOneDeclinedCall() throws {
        let items = try #require(MockScenario.toolApproval.seedConversations.first).items
        let calls = items.compactMap(\.toolCall)
        #expect(calls.filter { $0.approval == .pending }.count == 1)
        let declined = try #require(calls.first { $0.approval == .declined })
        let refusal = try #require(items.compactMap(\.toolResult).first { $0.callID == declined.callID })
        #expect(refusal.isError)
        #expect(calls.allSatisfy { !($0.approvalSummary ?? "").isEmpty })
        // The pending call has no result yet.
        let pending = try #require(calls.first { $0.approval == .pending })
        #expect(!items.contains { $0.toolResult?.callID == pending.callID })
    }

    @Test func artifactsAndFilesScenario() throws {
        let artifacts = try #require(MockScenario.artifactsAndFiles.seedConversations.first).items.compactMap(\.artifact)
        #expect(Set(artifacts.map(\.kind)) == [.inlineWidget, .artifact, .file])
        let widgetPayload = try #require(artifacts.first { $0.kind == .inlineWidget }?.payload)
        let widget = try JSONDecoder().decode(InteractiveWidgetPayload.self, from: Data(widgetPayload.jsonString().utf8))
        #expect(widget.html.contains("window.openChatUI.sendFollowUp"))
        #expect(widget.html.contains("type=\"range\""))
        let filePayload = try #require(artifacts.first { $0.kind == .file }?.payload)
        let file = try JSONDecoder().decode(FilePayload.self, from: Data(filePayload.jsonString().utf8))
        #expect(file.fileExtension == "csv")
        #expect(String(decoding: try #require(file.data), as: UTF8.self).hasPrefix("date,tasks_finished"))
    }

    @Test func workspaceShellHasPinnedAndProjectChats() {
        let conversations = MockScenario.workspaceShell.seedConversations
        #expect(conversations.contains { $0.isPinned })
        #expect(conversations.contains { $0.projectID != nil })
        #expect(conversations.contains { $0.projectID == nil && !$0.isPinned })
        #expect(MockScenario.workspaceShell.seedProjects.filter(\.isPinned).count >= 2)
    }

    @Test func toolApprovalReplyRequestsTheSameTool() async throws {
        let transport = MockTransport(scenario: .toolApproval)
        let events = try await TransportTestSupport.collect(transport.send(ChatRequest(model: "mock", items: [])))
        #expect(TransportTestSupport.completedCalls(in: events).map(\.name) == ["delete_reminder"])
        #expect(TransportTestSupport.finishReason(in: events) == .toolCalls)
    }
}
