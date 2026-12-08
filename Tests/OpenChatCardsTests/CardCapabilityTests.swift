import Foundation
import Testing
import OpenChatCore
import OpenChatModels
@testable import OpenChatCards

private func run(_ capability: some ChatCapability, _ json: String) async throws -> CapabilityResult {
    try await capability.execute(toolName: capability.tools[0].name, argumentsJSON: json, context: CapabilityContext(conversationID: UUID()))
}

private func requiredKeys(_ capability: some ChatCapability) -> Set<String> {
    let schema = capability.tools[0].parameters.jsonValue
    return Set(schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
}

private func onlyArtifact(_ result: CapabilityResult, capabilityID: String) throws -> ArtifactItem {
    #expect(!result.isError)
    #expect(result.artifacts.count == 1)
    let artifact = try #require(result.artifacts.first)
    #expect(artifact.capabilityID == capabilityID)
    #expect(artifact.kind == .inlineWidget)
    return artifact
}

@Suite("Card capabilities")
struct CardCapabilityTests {
    @Test("Every standard card capability owns one uniquely named, always-allowed tool")
    func standardCapabilities() {
        let capabilities = StandardCards.capabilities()
        #expect(capabilities.count == 10)
        let tools = capabilities.flatMap(\.tools).map(\.name)
        #expect(Set(tools).count == tools.count)
        #expect(capabilities.allSatisfy { $0.defaultApprovalPolicy == .alwaysAllow && $0.tools.count == 1 })
        #expect(Set(capabilities.map(\.id)) == [
            CapabilityID.imageCarousel, CapabilityID.weather, CapabilityID.recipe, CapabilityID.quiz,
            CapabilityID.stepCards, CapabilityID.linkPreview, CapabilityID.messageDraft,
            CapabilityID.translation, CapabilityID.sports, CapabilityID.productCard
        ])
    }

    @Test("Malformed or empty arguments return a plain error instead of a card", arguments: [
        "{not json", "{}", "[]", ""
    ])
    func malformedArguments(json: String) async throws {
        for capability in StandardCards.capabilities() {
            let result = try await run(capability, json)
            #expect(result.isError, "\(capability.id) accepted \(json)")
            #expect(result.artifacts.isEmpty)
            #expect(JSONValue.parse(result.output)?["error"]?.stringValue != nil)
        }
    }

    // MARK: Recipes

    @Test func recipeRoundTripsAndFillsMissingIDs() async throws {
        let capability = RecipeCapability()
        #expect(requiredKeys(capability) == ["title", "servings", "ingredients", "steps"])
        let json = #"""
        {"title":"Pancakes","servings":2,"summary":"Fluffy.","ingredients":[
          {"id":"i1","name":"flour","quantity":1.5,"unit":"cup"},
          {"id":"i2","name":"eggs","quantity":2},
          {"id":"i3","name":"salt","note":"a pinch"}],
         "steps":[{"id":"s1","text":"Mix.","timerSeconds":60},{"id":"s2","text":"Cook."}]}
        """#
        let artifact = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.recipe)
        let expected = RecipePayload(
            title: "Pancakes", summary: "Fluffy.", servings: 2,
            ingredients: [
                RecipeIngredient(id: "i1", name: "flour", quantity: 1.5, unit: .cup),
                RecipeIngredient(id: "i2", name: "eggs", quantity: 2),
                RecipeIngredient(id: "i3", name: "salt", note: "a pinch")
            ],
            steps: [RecipeStep(id: "s1", text: "Mix.", timerSeconds: 60), RecipeStep(id: "s2", text: "Cook.")]
        )
        #expect(try artifact.decodePayload(RecipePayload.self) == expected)

        let withoutIDs = #"{"title":"Toast","servings":1,"ingredients":[{"name":"bread"}],"steps":[{"text":"Toast it."}]}"#
        let decoded = try onlyArtifact(try await run(capability, withoutIDs), capabilityID: CapabilityID.recipe).decodePayload(RecipePayload.self)
        #expect(!decoded.ingredients[0].id.isEmpty)
        #expect(!decoded.steps[0].id.isEmpty)
    }

    @Test func recipeRejectsZeroServingsAndUnknownUnits() async throws {
        let zero = #"{"title":"X","servings":0,"ingredients":[{"name":"a"}],"steps":[{"text":"b"}]}"#
        #expect(try await run(RecipeCapability(), zero).isError)
        let badUnit = #"{"title":"X","servings":2,"ingredients":[{"name":"a","quantity":1,"unit":"handful"}],"steps":[{"text":"b"}]}"#
        #expect(try await run(RecipeCapability(), badUnit).isError)
    }

    // MARK: Quizzes

    @Test func quizRoundTripsAndDefaultsMode() async throws {
        let capability = QuizCapability()
        #expect(requiredKeys(capability) == ["title"])
        let json = #"""
        {"title":"Planets","questions":[{"id":"q1","prompt":"Closest to the Sun?","choices":["Venus","Mercury"],"correctIndex":1,"hint":"Smallest."}]}
        """#
        let payload = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.quiz).decodePayload(QuizPayload.self)
        #expect(payload == QuizPayload(title: "Planets", defaultMode: .quiz, questions: [
            .init(id: "q1", prompt: "Closest to the Sun?", choices: ["Venus", "Mercury"], correctIndex: 1, hint: "Smallest.")
        ]))

        let cardsOnly = #"{"title":"Terms","defaultMode":"quiz","flashcards":[{"front":"A","back":"B"}]}"#
        let flash = try onlyArtifact(try await run(capability, cardsOnly), capabilityID: CapabilityID.quiz).decodePayload(QuizPayload.self)
        #expect(flash.defaultMode == .flashcards)
        #expect(flash.flashcards.count == 1)
    }

    @Test("Quiz questions with an out-of-range answer or a single choice are rejected", arguments: [
        #"{"title":"T","questions":[{"prompt":"P","choices":["A","B"],"correctIndex":2}]}"#,
        #"{"title":"T","questions":[{"prompt":"P","choices":["A"],"correctIndex":0}]}"#,
        #"{"title":"T","questions":[],"flashcards":[]}"#
    ])
    func invalidQuiz(json: String) async throws {
        #expect(try await run(QuizCapability(), json).isError)
    }

    // MARK: Step cards

    @Test func stepCardsRoundTrip() async throws {
        let capability = StepCardsCapability()
        #expect(requiredKeys(capability) == ["title", "steps"])
        let json = #"{"title":"Tire","steps":[{"id":"a","title":"Remove","detail":"Pull it out."},{"id":"b","title":"Replace","detail":"Seat it."}]}"#
        let payload = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.stepCards).decodePayload(StepCardPayload.self)
        #expect(payload == StepCardPayload(title: "Tire", steps: [
            .init(id: "a", title: "Remove", detail: "Pull it out."),
            .init(id: "b", title: "Replace", detail: "Seat it.")
        ]))
        #expect(try await run(capability, #"{"title":"Tire","steps":[]}"#).isError)
    }

    // MARK: Message drafts

    @Test func messageDraftRoundTripsWithoutRecipients() async throws {
        let capability = MessageDraftCapability()
        #expect(requiredKeys(capability) == ["channel", "body"])
        let json = #"{"channel":"email","approach":"Polite","subject":"Faucet","body":"Hi Sam"}"#
        let payload = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.messageDraft).decodePayload(MessageDraftPayload.self)
        #expect(payload == MessageDraftPayload(channel: .email, approach: "Polite", subject: "Faucet", body: "Hi Sam"))
        #expect(try await run(capability, #"{"channel":"email","body":"   "}"#).isError)
        #expect(try await run(capability, #"{"channel":"fax","body":"Hi"}"#).isError)
    }

    @Test func messageDraftShareText() {
        let email = MessageDraftPayload(channel: .email, subject: "Faucet", body: "Hi")
        #expect(MessageDraftText.shareText(email) == "Subject: Faucet\n\nHi")
        let text = MessageDraftPayload(channel: .textMessage, subject: "Ignored", body: "Hi")
        #expect(MessageDraftText.shareText(text) == "Hi")
        #expect(MessageDraftText.sendTitle(.email) == "Send email")
        #expect(MessageDraftText.sendTitle(.textMessage) == "Send text")
    }

    // MARK: Translations

    @Test func translationRoundTrip() async throws {
        let capability = TranslationCapability()
        #expect(requiredKeys(capability) == ["sourceText", "sourceLanguage", "translatedText", "targetLanguage"])
        let json = #"{"sourceText":"Hello","sourceLanguage":"English","translatedText":"Olá","targetLanguage":"Portuguese"}"#
        let payload = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.translation).decodePayload(TranslationPayload.self)
        #expect(payload == TranslationPayload(sourceText: "Hello", sourceLanguage: "English", translatedText: "Olá", targetLanguage: "Portuguese"))
        #expect(try await run(capability, #"{"sourceText":"Hello","sourceLanguage":"English","translatedText":"","targetLanguage":"Portuguese"}"#).isError)
    }

    // MARK: Sports

    @Test func sportsRoundTripsISODates() async throws {
        let capability = SportsCapability()
        #expect(requiredKeys(capability) == ["kind", "league"])
        let json = #"""
        {"kind":"schedule","league":"Sample","games":[{"id":"g1","home":{"name":"Hawks","abbreviation":"HCH"},"away":{"name":"Lions"},"status":"scheduled","startDate":"2026-12-10T19:30:00Z"}]}
        """#
        let payload = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.sports).decodePayload(SportsPayload.self)
        let start = Date(timeIntervalSince1970: 1_796_931_000)
        #expect(payload == SportsPayload(kind: .schedule, league: "Sample", games: [
            .init(id: "g1", home: .init(name: "Hawks", abbreviation: "HCH"), away: .init(name: "Lions"), status: .scheduled, startDate: start)
        ]))
        #expect(try await run(capability, #"{"kind":"scoreboard","league":"Sample"}"#).isError)
    }

    @Test func sportsUsesProviderForQueries() async throws {
        struct Provider: SportsDataProvider {
            func sports(for query: SportsQuery) async throws -> SportsPayload {
                SportsPayload(kind: query.kind, league: query.league, standings: [.init(team: .init(name: query.team ?? "?"), rank: 1, wins: 3, losses: 1)])
            }
        }
        let capability = SportsCapability(provider: Provider())
        #expect(requiredKeys(capability) == ["kind", "league"])
        let result = try await run(capability, #"{"kind":"standings","league":"Sample","team":"Hawks"}"#)
        let payload = try onlyArtifact(result, capabilityID: CapabilityID.sports).decodePayload(SportsPayload.self)
        #expect(payload.kind == .standings)
        #expect(payload.standings.first?.team.name == "Hawks")
    }

    @Test func sportsText() {
        let hawks = SportsPayload.Team(name: "Hawks", abbreviation: "HCH")
        let lions = SportsPayload.Team(name: "Lions")
        let final = SportsPayload.Game(home: hawks, away: lions, homeScore: 98, awayScore: 102, status: .final)
        #expect(SportsText.winner(final) == .away)
        #expect(SportsText.status(final) == "Final")
        #expect(SportsText.matchup(final) == "Lions at HCH")
        let live = SportsPayload.Game(home: hawks, away: lions, homeScore: 50, awayScore: 50, status: .live, detail: "3rd quarter")
        #expect(SportsText.winner(live) == nil)
        #expect(SportsText.status(live) == "Live · 3rd quarter")
        let scheduled = SportsPayload.Game(home: hawks, away: lions, status: .scheduled, startDate: Date())
        #expect(SportsText.status(scheduled) == nil)
    }

    // MARK: Products

    @Test func productsRoundTripAndPickLayout() async throws {
        let capability = ProductCardCapability()
        #expect(requiredKeys(capability) == ["products"])
        let json = #"{"layout":"comparison","products":[{"id":"p1","name":"Quiet One","price":"$249","rating":4.6,"highlights":["30-hour battery"]},{"id":"p2","name":"Studio Air"}]}"#
        let payload = try onlyArtifact(try await run(capability, json), capabilityID: CapabilityID.productCard).decodePayload(ProductCardPayload.self)
        #expect(payload == ProductCardPayload(layout: .comparison, products: [
            .init(id: "p1", name: "Quiet One", price: "$249", rating: 4.6, highlights: ["30-hour battery"]),
            .init(id: "p2", name: "Studio Air")
        ]))
        #expect(ProductCardCapability.defaultLayout(productCount: 1) == .single)
        #expect(ProductCardCapability.defaultLayout(productCount: 3) == .comparison)
        #expect(ProductCardCapability.defaultLayout(productCount: 4) == .carousel)
        let single = try onlyArtifact(try await run(capability, #"{"products":[{"name":"Solo"}]}"#), capabilityID: CapabilityID.productCard)
        #expect(try single.decodePayload(ProductCardPayload.self).layout == .single)
    }

    @Test("Star ratings round to the nearest half star", arguments: [
        (4.6, ["star.fill", "star.fill", "star.fill", "star.fill", "star.leadinghalf.filled"]),
        (4.8, ["star.fill", "star.fill", "star.fill", "star.fill", "star.fill"]),
        (0.0, ["star", "star", "star", "star", "star"]),
        (9.0, ["star.fill", "star.fill", "star.fill", "star.fill", "star.fill"]),
        (-1.0, ["star", "star", "star", "star", "star"])
    ])
    func ratingStars(rating: Double, expected: [String]) {
        #expect(RatingStars.symbols(for: rating) == expected)
    }

    // MARK: Images, links, weather

    @Test func imagesDropNonWebURLs() async throws {
        let json = #"{"images":[{"id":"a","url":"https://example.com/a.jpg"},{"id":"b","url":"file:///etc/passwd"}]}"#
        let payload = try onlyArtifact(try await run(ImageCarouselCapability(), json), capabilityID: CapabilityID.imageCarousel).decodePayload(ImageCarouselPayload.self)
        #expect(payload.images.map(\.id) == ["a"])
        #expect(try await run(ImageCarouselCapability(), #"{"images":[{"url":"javascript:alert(1)"}]}"#).isError)
    }

    @Test func linkPreviewsMakeOneCardPerWebLink() async throws {
        let json = #"{"links":[{"url":"https://www.example.com/a","title":"A"},{"url":"https://example.org/b","title":"B"},{"url":"ftp://example.net/c","title":"C"}]}"#
        let result = try await run(LinkPreviewCapability(), json)
        #expect(!result.isError)
        #expect(result.artifacts.map(\.title) == ["A", "B"])
        #expect(result.artifacts.allSatisfy { $0.capabilityID == CapabilityID.linkPreview })
        let first = try #require(result.artifacts.first).decodePayload(LinkPreviewPayload.self)
        #expect(first.domain == "example.com")
    }

    @Test func weatherUsesProviderWhenConfigured() async throws {
        struct Provider: WeatherDataProvider {
            func weather(for query: WeatherQuery) async throws -> WeatherPayload {
                WeatherPayload(locationName: query.locationName, unit: query.unit, current: .init(temperature: 21, condition: "Sunny", symbolName: "sun.max"))
            }
        }
        let capability = WeatherCapability(provider: Provider())
        #expect(requiredKeys(capability) == ["location"])
        let payload = try onlyArtifact(try await run(capability, #"{"location":"Lisbon","unit":"celsius"}"#), capabilityID: CapabilityID.weather).decodePayload(WeatherPayload.self)
        #expect(payload.locationName == "Lisbon")
        #expect(payload.unit == .celsius)

        let manual = #"{"locationName":"Oslo","unit":"celsius","current":{"temperature":-2,"condition":"Snow","symbolName":"cloud.snow"}}"#
        let fromPayload = try onlyArtifact(try await run(WeatherCapability(), manual), capabilityID: CapabilityID.weather).decodePayload(WeatherPayload.self)
        #expect(fromPayload.current.temperature == -2)
        #expect(fromPayload.hourly.isEmpty)
    }
}

@Suite("Card logic")
struct CardLogicTests {
    @Test func quizProgressGradesFirstAnswerOnly() {
        let questions: [QuizPayload.Question] = [
            .init(id: "a", prompt: "1", choices: ["x", "y"], correctIndex: 0),
            .init(id: "b", prompt: "2", choices: ["x", "y", "z"], correctIndex: 2)
        ]
        var progress = QuizProgress(questions: questions)
        #expect(progress.positionText == "Question 1 of 2")
        progress.goNext()
        #expect(progress.currentIndex == 0, "Can't skip an unanswered question")
        progress.select(1)
        progress.select(0)
        #expect(progress.selection(for: questions[0]) == 1, "The first answer counts")
        progress.showResults()
        #expect(!progress.isShowingResults, "Results only after the last question")
        progress.goNext()
        progress.select(5)
        #expect(!progress.isCurrentAnswered, "Out-of-range choices are ignored")
        progress.select(2)
        progress.showResults()
        #expect(progress.isShowingResults)
        #expect(progress.correctCount == 1)
        #expect(progress.incorrectCount == 1)
        #expect(progress.percentCorrect == 50)
        progress.reset()
        #expect(progress.answeredCount == 0 && progress.currentIndex == 0 && !progress.isShowingResults)
    }

    @Test func quizProgressRestoresOnlyValidState() {
        let questions: [QuizPayload.Question] = [.init(id: "a", prompt: "1", choices: ["x", "y"], correctIndex: 0)]
        var progress = QuizProgress(questions: questions)
        progress.select(0)
        progress.showResults()
        let restored = QuizProgress(questions: questions, state: progress.jsonValue)
        #expect(restored == progress)

        let hostile: JSONValue = ["selections": ["a": 9, "zzz": 0], "index": 40, "results": true]
        let sanitized = QuizProgress(questions: questions, state: hostile)
        #expect(sanitized.selections.isEmpty)
        #expect(sanitized.currentIndex == 0)
        #expect(!sanitized.isShowingResults)
    }

    @Test func stepNavigatorClamps() {
        var navigator = StepNavigator(count: 3, index: 10)
        #expect(navigator.index == 2 && !navigator.canGoNext)
        navigator.next()
        #expect(navigator.index == 2)
        navigator.select(-4)
        #expect(navigator.index == 0 && !navigator.canGoBack)
        #expect(navigator.positionText == "Step 1 of 3")
        var empty = StepNavigator(count: 0)
        empty.next()
        #expect(empty.index == 0 && !empty.canGoNext && !empty.canGoBack)
    }

    @Test("Countdown text rounds partial seconds up", arguments: [
        (599.0, "9:59"), (599.2, "10:00"), (0.0, "0:00"), (3_723.0, "1:02:03"), (-5.0, "0:00"), (Double.nan, "0:00")
    ])
    func countdownText(seconds: Double, expected: String) {
        #expect(CountdownFormatter.string(seconds: seconds) == expected)
    }

    @Test func countdownTimerPausesAndFinishes() {
        let start = Date(timeIntervalSince1970: 0)
        var timer = CountdownTimer(duration: 60)
        #expect(timer.remaining(at: start.addingTimeInterval(30)) == 60, "Not started yet")
        timer.start(at: start)
        timer.pause(at: start.addingTimeInterval(20))
        #expect(timer.remaining(at: start.addingTimeInterval(500)) == 40, "Paused time doesn't count")
        timer.start(at: start.addingTimeInterval(100))
        #expect(timer.remaining(at: start.addingTimeInterval(110)) == 30)
        #expect(timer.isFinished(at: start.addingTimeInterval(200)))
        #expect(timer.remaining(at: start.addingTimeInterval(200)) == 0)
        timer.reset()
        #expect(!timer.hasProgress && timer.remaining(at: start) == 60)
    }

    @Test func recipeText() {
        let recipe = RecipePayload(
            title: "Pasta", summary: "Quick.", servings: 4,
            ingredients: [
                RecipeIngredient(name: "spaghetti", quantity: 450, unit: .gram),
                RecipeIngredient(name: "olive oil", quantity: 3, unit: .tablespoon),
                RecipeIngredient(name: "garlic", quantity: 4, note: "sliced"),
                RecipeIngredient(name: "lemon juice", quantity: 0.25, unit: .cup),
                RecipeIngredient(name: "salt", note: "to taste")
            ],
            steps: [RecipeStep(text: "Boil."), RecipeStep(text: "Toss.")]
        )
        #expect(RecipeText.servingsAndSteps(recipe) == "Serves 4 · 2 steps")
        #expect(RecipeText.ingredientCount(recipe) == "5 ingredients")
        #expect(RecipeText.ingredientPreview(recipe) == "spaghetti, olive oil, garlic, lemon juice, and more")
        #expect(RecipeText.preferredSystem(for: recipe) == .us)
        #expect(RecipeText.quantityText(recipe.ingredients[3]) == "1/4 cup")
        #expect(RecipeText.quantityText(recipe.ingredients[4]).isEmpty)
        #expect(RecipeText.nameText(recipe.ingredients[2]) == "garlic (sliced)")
        let text = RecipeText.plainText(recipe)
        #expect(text.hasPrefix("Pasta\nServes 4\n\nIngredients\n- 450 g spaghetti"))
        #expect(text.contains("\n2. Toss."))
        #expect(text.hasSuffix("Notes\nQuick."))
    }

    @Test("Weather sky follows the condition symbol", arguments: [
        ("sun.max", WeatherSky.clear), ("cloud.sun", WeatherSky.partlyCloudy), ("cloud", WeatherSky.cloudy),
        ("cloud.rain", WeatherSky.rain), ("cloud.drizzle", WeatherSky.rain), ("cloud.snow", WeatherSky.snow),
        ("cloud.bolt.rain", WeatherSky.storm), ("moon.stars", WeatherSky.night), ("cloud.fog", WeatherSky.fog),
        ("questionmark", WeatherSky.cloudy)
    ] as [(String, WeatherSky)])
    func weatherSky(symbol: String, expected: WeatherSky) {
        #expect(WeatherSky(symbolName: symbol) == expected)
    }

    @Test func weatherAndCardText() {
        #expect(WeatherText.temperature(17.6) == "18°")
        #expect(WeatherText.temperature(.infinity) == "--")
        #expect(WeatherText.highLow(.init(temperature: 1, condition: "", symbolName: "", high: 20, low: 13)) == "H:20°  L:13°")
        #expect(WeatherText.highLow(.init(temperature: 1, condition: "", symbolName: "")) == nil)
        #expect(CardText.count(1, "step", "steps") == "1 step")
        #expect(CardText.domain(of: URL(string: "https://www.example.com/a")!) == "example.com")
        #expect(CardText.faviconURL(for: URL(string: "https://example.com/page")!)?.absoluteString == "https://example.com/favicon.ico")
        #expect(CardText.faviconURL(for: URL(string: "mailto:sam@example.com")!) == nil)
    }
}
