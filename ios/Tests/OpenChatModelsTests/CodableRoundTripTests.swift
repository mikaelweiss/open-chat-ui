import Foundation
import Testing
@testable import OpenChatModels

@Suite("Codable round trips")
struct CodableRoundTripTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_765_000_000)

    private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: encoder.encode(value))
    }

    @Test func conversationWithEveryItemKindSurvivesPersistence() throws {
        let attachment = ChatAttachment(kind: .image, filename: "photo.jpg", mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF]))
        let conversation = ChatConversation(
            title: "Trip planning",
            items: [
                .message(MessageItem(id: "u1", role: .user, parts: [.text("Plan a trip"), .image(attachment)], createdAt: fixedDate)),
                .reasoning(ReasoningItem(id: "r1", summary: ["Checking dates"], encryptedContent: "opaque==", startedAt: fixedDate, completedAt: fixedDate)),
                .toolCall(ToolCallItem(id: "t1", callID: "call_1", name: "get_weather", argumentsJSON: #"{"city":"Lisbon"}"#, origin: .mcp(serverID: "srv"), approval: .allowedOnce)),
                .toolResult(ToolResultItem(id: "tr1", callID: "call_1", name: "get_weather", output: #"{"temp":21}"#, createdAt: fixedDate)),
                .artifact(ArtifactItem(id: "a1", kind: .file, title: "Plan", mimeType: "text/csv", filename: "plan.csv", storage: .data(Data("a,b\n".utf8)), createdAt: fixedDate)),
                .message(MessageItem(
                    id: "m1",
                    role: .assistant,
                    parts: [.text("Here's a plan."), .citation(Citation(id: "c1", title: "Guide", url: URL(string: "https://example.com/guide")))],
                    createdAt: fixedDate,
                    feedback: .positive,
                    usage: TokenUsage(inputTokens: 10, outputTokens: 20, reasoningTokens: 5),
                    finishReason: .stop
                ))
            ],
            createdAt: fixedDate,
            projectID: UUID(),
            isPinned: true,
            reasoningEffort: ReasoningEffort.high,
            previousResponseID: "resp_1"
        )
        #expect(try roundTrip(conversation) == conversation)
    }

    @Test func encryptedReasoningIsPreservedVerbatim() throws {
        let blob = "gAAAAABn+/=="
        let decoded = try roundTrip(ReasoningItem(summary: [], encryptedContent: blob, startedAt: fixedDate))
        #expect(decoded.encryptedContent == blob)
    }

    @Test func everyCapabilityPayloadRoundTrips() throws {
        let url = URL(string: "https://example.com/a")!
        let payloads: [any Codable & Equatable] = [
            ChartPayload(kind: .line, title: "Sales", xAxisLabel: "Month", series: [.init(name: "A", points: [.init(label: "Jan", x: 1, y: 2)])]),
            MapPayload(title: "Cafes", center: GeoCoordinate(latitude: 38.7, longitude: -9.1), spanDegrees: 0.05, pins: [.init(id: "p", title: "Cafe", coordinate: GeoCoordinate(latitude: 38.7, longitude: -9.1))]),
            PlaceListPayload(title: "Places", places: [.init(id: "1", name: "Park", rating: 4.5, imageURL: url)]),
            ImageCarouselPayload(images: [.init(id: "i", url: url, caption: "View")]),
            WeatherPayload(locationName: "Lisbon", unit: .celsius, current: .init(temperature: 21, condition: "Sunny", symbolName: "sun.max"), hourly: [.init(date: fixedDate, temperature: 20, symbolName: "sun.max")], daily: [.init(date: fixedDate, high: 24, low: 15, symbolName: "sun.max")]),
            RecipePayload(title: "Soup", servings: 2, ingredients: [RecipeIngredient(id: "i", name: "water", quantity: 1, unit: .liter)], steps: [RecipeStep(id: "s", text: "Boil", timerSeconds: 60)]),
            QuizPayload(title: "Capitals", questions: [.init(id: "q", prompt: "Capital of France?", choices: ["Paris", "Rome"], correctIndex: 0)], flashcards: [.init(id: "f", front: "A", back: "B")]),
            StepCardPayload(title: "Setup", steps: [.init(id: "s", title: "Plug in", detail: "Connect the cable.")]),
            LinkPreviewPayload(url: url, title: "Example", snippet: "Snippet"),
            MessageDraftPayload(channel: .email, approach: "Friendly", recipients: ["a@example.com"], subject: "Hi", body: "Hello"),
            TranslationPayload(sourceText: "Hello", sourceLanguage: "English", translatedText: "Hola", targetLanguage: "Spanish"),
            SportsPayload(kind: .scoreboard, league: "NBA", games: [.init(id: "g", home: .init(name: "Home"), away: .init(name: "Away"), homeScore: 100, awayScore: 98, status: .final)]),
            ProductCardPayload(layout: .comparison, products: [.init(id: "p", name: "Headphones", price: "$99", highlights: ["Quiet"])]),
            ReminderActionPayload(action: .create, title: "Call mom", dueDate: fixedDate),
            CalendarActionPayload(action: .create, title: "Lunch", startDate: fixedDate, endDate: fixedDate.addingTimeInterval(3_600)),
            InteractiveWidgetPayload(title: "Calculator", html: "<p>Hi</p>"),
            ArtifactPayload(title: "Page", contentType: .html, content: "<h1>Hi</h1>"),
            FilePayload(filename: "data.csv", mimeType: "text/csv", base64Data: Data("a,b".utf8).base64EncodedString())
        ]
        for payload in payloads {
            #expect(try roundTripAny(payload), "Round trip failed for \(type(of: payload))")
        }
    }

    private func roundTripAny<T: Codable & Equatable>(_ value: T) throws -> Bool {
        try roundTrip(value) == value
    }

    @Test func unknownFinishReasonDecodesInsteadOfFailing() throws {
        let decoded = try JSONDecoder().decode([FinishReason].self, from: Data(#"["stop","something_new"]"#.utf8))
        #expect(decoded == [.stop, .unknown])
    }

    @Test func providerFinishReasonsMapToCanonicalCases() {
        #expect(FinishReason(providerValue: "end_turn") == .stop)
        #expect(FinishReason(providerValue: "max_tokens") == .length)
        #expect(FinishReason(providerValue: "tool_use") == .toolCalls)
        #expect(FinishReason(providerValue: "SAFETY") == .contentFilter)
        #expect(FinishReason(providerValue: "weird") == .unknown)
    }

    @Test func toolSchemaEncodesAsJSONSchema() throws {
        let tool = ChatToolDefinition(
            name: "get_weather",
            description: "Gets the weather.",
            parameters: .object(properties: ["city": .string(description: "City name"), "unit": .string(enumValues: ["c", "f"])], required: ["city"])
        )
        let schema = tool.parameters.jsonValue
        #expect(schema["type"] == "object")
        #expect(schema["required"] == ["city"])
        #expect(schema["properties"]?["unit"]?["enum"] == ["c", "f"])
        #expect(schema["additionalProperties"] == false)

        let decoded = try roundTrip(tool)
        #expect(decoded.parameters.jsonValue == schema)
    }

    @Test func jsonValueKeepsIntegersIntegral() {
        let value: JSONValue = ["count": 3, "ratio": 0.5, "name": "x", "flag": true, "none": nil]
        #expect(value.jsonString() == #"{"count":3,"flag":true,"name":"x","none":null,"ratio":0.5}"#)
        #expect(JSONValue.parse(value.jsonString()) == value)
    }

    @Test func jsonValueParseRejectsMalformedInput() {
        #expect(JSONValue.parse("{\"a\":") == nil)
        #expect(JSONValue.parse("") == nil)
        #expect(JSONValue.parse(Data([0xFF, 0xFE])) == nil)
    }

    @Test func emptyReasoningHasNoVisibleContent() {
        #expect(!ReasoningItem(summary: [], content: "").hasVisibleContent)
        #expect(!ReasoningItem(summary: ["  ", "\n"], content: " \n ").hasVisibleContent)
        #expect(!ReasoningItem(summary: [], encryptedContent: "opaque").hasVisibleContent)
        #expect(ReasoningItem(summary: [], content: "Thinking").hasVisibleContent)
        #expect(ReasoningItem(summary: ["Plan"], content: "raw").displayText == "Plan")
    }

    @Test func appendTextMergesIntoTrailingTextPart() {
        var message = MessageItem(role: .assistant, parts: [])
        message.appendText("Hel")
        message.appendText("lo")
        #expect(message.parts == [.text("Hello")])
        message.parts.append(.citation(Citation(title: "Source")))
        message.appendText(" again")
        #expect(message.parts.count == 3)
        #expect(message.text == "Hello again")
    }

    @Test func suggestedTitleIsShortAndCollapsesWhitespace() {
        #expect(ChatConversation.suggestedTitle(from: "  Plan\n\na   trip ") == "Plan a trip")
        #expect(ChatConversation.suggestedTitle(from: "   ") == ChatConversation.untitled)
        let long = String(repeating: "word ", count: 30)
        let title = ChatConversation.suggestedTitle(from: long)
        #expect(title.count <= 49)
        #expect(title.hasSuffix("…"))
    }

    @Test("Model lists without the newer fields decode with defaults")
    func modelDescriptorDefaults() throws {
        let json = #"{"id":"m","displayName":"Model","supportsReasoning":true}"#
        let model = try JSONDecoder().decode(ModelDescriptor.self, from: Data(json.utf8))
        #expect(model.isFeatured)
        #expect(model.notice == nil)
        #expect(model.reasoningEfforts == [.low, .medium, .high])
        #expect(model.supportsTools)

        let featuredOff = ModelDescriptor(id: "o", displayName: "Old", isFeatured: false, notice: "Going away", reasoningEfforts: [.high])
        let roundTripped = try JSONDecoder().decode(ModelDescriptor.self, from: JSONEncoder().encode(featuredOff))
        #expect(roundTripped == featuredOff)
    }
}
