import Foundation
import OpenChatCore
import OpenChatModels

/// Normalizes model-written tool arguments before decoding them into L0 payloads.
///
/// Models rarely send item IDs or empty arrays, but the payload types require them, so missing
/// values are filled in here instead of failing the whole card.
enum CardArguments {
    static let log = OpenChatLog(category: "Cards")

    /// Sets `defaults` for keys that are missing or `null`.
    static func withDefaults(_ value: JSONValue, _ defaults: [String: JSONValue]) -> JSONValue {
        guard case .object(var object) = value else { return value }
        for (key, fallback) in defaults where object[key] == nil || object[key] == .null {
            object[key] = fallback
        }
        return .object(object)
    }

    /// Applies `transform` to every element of the array stored at `key`.
    static func mapArray(_ value: JSONValue, key: String, _ transform: (JSONValue) -> JSONValue) -> JSONValue {
        guard case .object(var object) = value, case .array(let items)? = object[key] else { return value }
        object[key] = .array(items.map(transform))
        return .object(object)
    }

    static func withID(_ value: JSONValue) -> JSONValue {
        withDefaults(value, ["id": .string(UUID().uuidString)])
    }

    static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) -> T? {
        do {
            return try PayloadCoding.decode(type, from: value)
        } catch {
            log.error("Card arguments for \(T.self) failed to decode: \(error)")
            return nil
        }
    }

    static func isNonEmpty(_ text: String?) -> Bool {
        !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private let webURLSchema = JSONSchemaValue.string(description: "An https URL.")

// MARK: - Images

public struct ImageCarouselCapability: ChatCapability {
    public static let toolName = "show_images"

    public let id = CapabilityID.imageCarousel
    public let displayName = "Images"
    public let systemImage = "photo.on.rectangle"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "title": .string(description: "Optional heading shown above the images."),
        "images": .array(items: .object(properties: [
            "url": .string(description: "Direct https URL of the image file."),
            "caption": .string(description: "Short caption."),
            "altText": .string(description: "What the image shows, read by VoiceOver."),
            "sourceURL": .string(description: "Page the image comes from.")
        ], required: ["url"]), description: "Images to show, in order.")
    ], required: ["images"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show a horizontal row of images the person can tap to view full screen.", parameters: Self.schema)]
    }

    static func payload(from argumentsJSON: String) -> ImageCarouselPayload? {
        let value = CardArguments.mapArray(ToolArguments(argumentsJSON).value, key: "images", CardArguments.withID)
        guard var payload = CardArguments.decode(ImageCarouselPayload.self, from: value) else { return nil }
        payload.images = payload.images.filter { CardText.isWebURL($0.url) }
        return payload.images.isEmpty ? nil : payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The images were missing or not valid web addresses, so they couldn't be shown.")
        }
        return .card(capabilityID: id, title: payload.title ?? "Images", payload: payload, summary: "Showed " + CardText.count(payload.images.count, "image", "images") + ".")
    }
}

// MARK: - Weather

public struct WeatherCapability: ChatCapability {
    public static let toolName = "show_weather"

    public let id = CapabilityID.weather
    public let displayName = "Weather"
    public let systemImage = "cloud.sun"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow
    public let provider: (any WeatherDataProvider)?

    public init(provider: (any WeatherDataProvider)? = nil) {
        self.provider = provider
    }

    static let querySchema: JSONSchemaValue = .object(properties: [
        "location": .string(description: "City or place name, for example \"Lisbon\"."),
        "unit": .string(description: "Temperature unit.", enumValues: ["celsius", "fahrenheit"])
    ], required: ["location"])

    static let payloadSchema: JSONSchemaValue = .object(properties: [
        "locationName": .string(description: "Place name shown on the card."),
        "unit": .string(description: "Temperature unit.", enumValues: ["celsius", "fahrenheit"]),
        "current": .object(properties: [
            "temperature": .number(description: "Current temperature."),
            "apparentTemperature": .number(description: "Feels-like temperature."),
            "condition": .string(description: "Plain condition, for example \"Partly cloudy\"."),
            "symbolName": .string(description: "SF Symbol name, for example \"cloud.sun\"."),
            "high": .number(description: "Today's high."),
            "low": .number(description: "Today's low."),
            "humidity": .number(description: "Relative humidity from 0 to 1."),
            "windSpeed": .number(description: "Wind speed.")
        ], required: ["temperature", "condition", "symbolName"]),
        "hourly": .array(items: .object(properties: [
            "date": .string(description: "ISO 8601 date-time."),
            "temperature": .number(),
            "symbolName": .string(description: "SF Symbol name."),
            "precipitationChance": .number(description: "From 0 to 1.")
        ], required: ["date", "temperature", "symbolName"])),
        "daily": .array(items: .object(properties: [
            "date": .string(description: "ISO 8601 date."),
            "high": .number(),
            "low": .number(),
            "symbolName": .string(description: "SF Symbol name."),
            "precipitationChance": .number(description: "From 0 to 1.")
        ], required: ["date", "high", "low", "symbolName"])),
        "attribution": .string(description: "Data source credit.")
    ], required: ["locationName", "unit", "current"])

    public var tools: [ChatToolDefinition] {
        let description = provider == nil
            ? "Show a weather card with current conditions and an hourly forecast you provide."
            : "Look up and show current weather and the hourly forecast for a place."
        return [ChatToolDefinition(name: Self.toolName, description: description, parameters: provider == nil ? Self.payloadSchema : Self.querySchema)]
    }

    static func payload(from value: JSONValue) -> WeatherPayload? {
        CardArguments.decode(WeatherPayload.self, from: CardArguments.withDefaults(value, ["hourly": [], "daily": []]))
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        let arguments = ToolArguments(argumentsJSON)
        if let provider, let location = arguments.string("location") {
            let unit = arguments.string("unit").flatMap(TemperatureUnit.init(rawValue:)) ?? (context.locale.measurementSystem == .us ? .fahrenheit : .celsius)
            do {
                let payload = try await provider.weather(for: WeatherQuery(locationName: location, unit: unit))
                return .card(capabilityID: id, title: "Weather in \(payload.locationName)", payload: payload, summary: "\(payload.current.condition), \(WeatherText.temperature(payload.current.temperature))")
            } catch {
                CardArguments.log.error("Weather lookup failed: \(error)")
                return .failure("The weather couldn't be loaded right now. Try again later.")
            }
        }
        guard let payload = Self.payload(from: arguments.value) else {
            return .failure(provider == nil ? "Weather details were missing, so the card couldn't be shown." : "Say which place to get the weather for.")
        }
        return .card(capabilityID: id, title: "Weather in \(payload.locationName)", payload: payload, summary: "\(payload.current.condition), \(WeatherText.temperature(payload.current.temperature))")
    }
}

// MARK: - Recipes

public struct RecipeCapability: ChatCapability {
    public static let toolName = "show_recipe"

    public let id = CapabilityID.recipe
    public let displayName = "Recipes"
    public let systemImage = "fork.knife"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "title": .string(description: "Recipe name."),
        "summary": .string(description: "One or two sentences about the dish, shown as Notes."),
        "servings": .integer(description: "Number of servings the quantities make."),
        "prepMinutes": .integer(description: "Prep time in minutes."),
        "cookMinutes": .integer(description: "Cook time in minutes."),
        "imageURL": webURLSchema,
        "ingredients": .array(items: .object(properties: [
            "name": .string(description: "Ingredient name, for example \"olive oil\"."),
            "quantity": .number(description: "Amount as a number. Leave out for \"to taste\"."),
            "unit": .string(description: "Unit. Leave out for counted items such as eggs.", enumValues: RecipeUnit.allCases.map(\.rawValue)),
            "note": .string(description: "Preparation note, for example \"finely chopped\".")
        ], required: ["name"])),
        "steps": .array(items: .object(properties: [
            "text": .string(description: "What to do in this step."),
            "timerSeconds": .integer(description: "Optional timer length in seconds.")
        ], required: ["text"]))
    ], required: ["title", "servings", "ingredients", "steps"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show a recipe card with scalable ingredients, US and metric units, and step timers.", parameters: Self.schema)]
    }

    static func normalize(_ value: JSONValue) -> JSONValue {
        let withIngredients = CardArguments.mapArray(value, key: "ingredients", CardArguments.withID)
        return CardArguments.mapArray(withIngredients, key: "steps", CardArguments.withID)
    }

    static func payload(from argumentsJSON: String) -> RecipePayload? {
        guard let payload = CardArguments.decode(RecipePayload.self, from: normalize(ToolArguments(argumentsJSON).value)),
              payload.servings >= 1, !payload.ingredients.isEmpty, !payload.steps.isEmpty else { return nil }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The recipe needs a title, servings, ingredients, and steps before it can be shown.")
        }
        return .card(capabilityID: id, title: payload.title, payload: payload, summary: RecipeText.servingsAndSteps(payload))
    }
}

// MARK: - Quizzes

public struct QuizCapability: ChatCapability {
    public static let toolName = "show_quiz"

    public let id = CapabilityID.quiz
    public let displayName = "Quizzes and flashcards"
    public let systemImage = "graduationcap"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "title": .string(description: "Quiz title."),
        "defaultMode": .string(description: "Which side opens first.", enumValues: ["quiz", "flashcards"]),
        "questions": .array(items: .object(properties: [
            "prompt": .string(description: "The question."),
            "choices": .array(items: .string(), description: "Two to five answer choices."),
            "correctIndex": .integer(description: "Zero-based index of the correct choice."),
            "hint": .string(description: "Optional hint."),
            "explanation": .string(description: "Why the answer is correct.")
        ], required: ["prompt", "choices", "correctIndex"])),
        "flashcards": .array(items: .object(properties: [
            "front": .string(description: "Term or question."),
            "back": .string(description: "Definition or answer.")
        ], required: ["front", "back"]))
    ], required: ["title"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show an interactive multiple-choice quiz, flashcards, or both.", parameters: Self.schema)]
    }

    static func normalize(_ value: JSONValue) -> JSONValue {
        let hasQuestions = !(value["questions"]?.arrayValue ?? []).isEmpty
        var normalized = CardArguments.withDefaults(value, [
            "questions": [],
            "flashcards": [],
            "defaultMode": hasQuestions ? "quiz" : "flashcards"
        ])
        normalized = CardArguments.mapArray(normalized, key: "questions", CardArguments.withID)
        return CardArguments.mapArray(normalized, key: "flashcards", CardArguments.withID)
    }

    static func payload(from argumentsJSON: String) -> QuizPayload? {
        guard var payload = CardArguments.decode(QuizPayload.self, from: normalize(ToolArguments(argumentsJSON).value)) else { return nil }
        let validQuestions = payload.questions.allSatisfy { $0.choices.count >= 2 && $0.choices.indices.contains($0.correctIndex) }
        guard validQuestions, !(payload.questions.isEmpty && payload.flashcards.isEmpty) else { return nil }
        if payload.questions.isEmpty { payload.defaultMode = .flashcards }
        if payload.flashcards.isEmpty { payload.defaultMode = .quiz }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The quiz needs questions with at least two choices and a valid correct answer, or flashcards.")
        }
        var parts: [String] = []
        if !payload.questions.isEmpty { parts.append(CardText.count(payload.questions.count, "question", "questions")) }
        if !payload.flashcards.isEmpty { parts.append(CardText.count(payload.flashcards.count, "flashcard", "flashcards")) }
        return .card(capabilityID: id, title: payload.title, payload: payload, summary: parts.joined(separator: " and "))
    }
}

// MARK: - Step cards

public struct StepCardsCapability: ChatCapability {
    public static let toolName = "show_steps"

    public let id = CapabilityID.stepCards
    public let displayName = "Step-by-step guides"
    public let systemImage = "list.number"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "title": .string(description: "What the steps accomplish."),
        "steps": .array(items: .object(properties: [
            "title": .string(description: "Short step title."),
            "detail": .string(description: "What to do."),
            "imageURL": webURLSchema
        ], required: ["title", "detail"]))
    ], required: ["title", "steps"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show numbered steps the person can page through one at a time.", parameters: Self.schema)]
    }

    static func payload(from argumentsJSON: String) -> StepCardPayload? {
        let value = CardArguments.mapArray(ToolArguments(argumentsJSON).value, key: "steps", CardArguments.withID)
        guard let payload = CardArguments.decode(StepCardPayload.self, from: value), !payload.steps.isEmpty else { return nil }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The guide needs a title and at least one step.")
        }
        return .card(capabilityID: id, title: payload.title, payload: payload, summary: CardText.count(payload.steps.count, "step", "steps"))
    }
}

// MARK: - Link previews

/// Tool arguments for `show_link_previews`.
public struct LinkPreviewListPayload: Sendable, Hashable, Codable {
    public var links: [LinkPreviewPayload]

    public init(links: [LinkPreviewPayload]) {
        self.links = links
    }
}

public struct LinkPreviewCapability: ChatCapability {
    public static let toolName = "show_link_previews"

    public let id = CapabilityID.linkPreview
    public let displayName = "Link previews"
    public let systemImage = "link"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "links": .array(items: .object(properties: [
            "url": .string(description: "Page URL (https)."),
            "title": .string(description: "Page title."),
            "snippet": .string(description: "One or two sentences about the page."),
            "siteName": .string(description: "Name of the website."),
            "imageURL": webURLSchema
        ], required: ["url", "title"]), description: "Pages to preview, most relevant first.")
    ], required: ["links"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show preview cards for web pages the person can open.", parameters: Self.schema)]
    }

    static func links(from argumentsJSON: String) -> [LinkPreviewPayload] {
        guard let payload = CardArguments.decode(LinkPreviewListPayload.self, from: ToolArguments(argumentsJSON).value) else { return [] }
        return payload.links.filter { CardText.isWebURL($0.url) }
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        let links = Self.links(from: argumentsJSON)
        guard !links.isEmpty else {
            return .failure("The links were missing or not valid web addresses, so no previews were shown.")
        }
        let artifacts = links.map { ArtifactItem.card(capabilityID: id, title: $0.title, payload: $0) }
        let output: JSONValue = [
            "status": "shown",
            "count": .number(Double(links.count)),
            "titles": .array(links.map { .string($0.title) })
        ]
        return .json(output, artifacts: artifacts)
    }
}

// MARK: - Message drafts

public struct MessageDraftCapability: ChatCapability {
    public static let toolName = "draft_message"

    public let id = CapabilityID.messageDraft
    public let displayName = "Message drafts"
    public let systemImage = "envelope"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "channel": .string(description: "Email or text message.", enumValues: ["email", "textMessage"]),
        "approach": .string(description: "Short description of the tone or strategy."),
        "recipients": .array(items: .string(), description: "Email addresses or phone numbers, if known."),
        "subject": .string(description: "Email subject line."),
        "body": .string(description: "The full message.")
    ], required: ["channel", "body"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show a ready-to-send email or text message draft. Nothing is sent until the person taps Send.", parameters: Self.schema)]
    }

    static func payload(from argumentsJSON: String) -> MessageDraftPayload? {
        let value = CardArguments.withDefaults(ToolArguments(argumentsJSON).value, ["recipients": []])
        guard let payload = CardArguments.decode(MessageDraftPayload.self, from: value), CardArguments.isNonEmpty(payload.body) else { return nil }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The draft needs a channel and a message body.")
        }
        let title = payload.subject.flatMap { CardArguments.isNonEmpty($0) ? $0 : nil } ?? MessageDraftText.channelTitle(payload.channel) + " draft"
        return .card(capabilityID: id, title: title, payload: payload, summary: "The draft is shown. It hasn't been sent.")
    }
}

// MARK: - Translations

public struct TranslationCapability: ChatCapability {
    public static let toolName = "show_translation"

    public let id = CapabilityID.translation
    public let displayName = "Translations"
    public let systemImage = "character.bubble"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "sourceText": .string(description: "Original text."),
        "sourceLanguage": .string(description: "Language name in English, for example \"English\"."),
        "translatedText": .string(description: "Translated text."),
        "targetLanguage": .string(description: "Language name in English, for example \"Portuguese\"."),
        "pronunciation": .string(description: "Optional pronunciation guide.")
    ], required: ["sourceText", "sourceLanguage", "translatedText", "targetLanguage"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show original and translated text side by side with Copy and Read Aloud.", parameters: Self.schema)]
    }

    static func payload(from argumentsJSON: String) -> TranslationPayload? {
        guard let payload = CardArguments.decode(TranslationPayload.self, from: ToolArguments(argumentsJSON).value),
              CardArguments.isNonEmpty(payload.sourceText), CardArguments.isNonEmpty(payload.translatedText) else { return nil }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The translation needs the original text, the translated text, and both languages.")
        }
        return .card(capabilityID: id, title: "Translation", payload: payload, summary: "\(payload.sourceLanguage) to \(payload.targetLanguage)")
    }
}

// MARK: - Sports

public struct SportsCapability: ChatCapability {
    public static let toolName = "show_sports"

    public let id = CapabilityID.sports
    public let displayName = "Sports"
    public let systemImage = "sportscourt"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow
    public let provider: (any SportsDataProvider)?

    public init(provider: (any SportsDataProvider)? = nil) {
        self.provider = provider
    }

    private static let kindSchema = JSONSchemaValue.string(description: "Which layout to show.", enumValues: ["scoreboard", "schedule", "standings"])

    private static let teamSchema: JSONSchemaValue = .object(properties: [
        "name": .string(description: "Full team name."),
        "abbreviation": .string(description: "Two to four letter abbreviation."),
        "logoURL": webURLSchema
    ], required: ["name"])

    static let querySchema: JSONSchemaValue = .object(properties: [
        "kind": kindSchema,
        "league": .string(description: "League name, for example \"NBA\"."),
        "team": .string(description: "Optional team to focus on."),
        "date": .string(description: "Optional ISO 8601 date.")
    ], required: ["kind", "league"])

    static let payloadSchema: JSONSchemaValue = .object(properties: [
        "kind": kindSchema,
        "league": .string(description: "League name."),
        "title": .string(description: "Card title."),
        "games": .array(items: .object(properties: [
            "home": teamSchema,
            "away": teamSchema,
            "homeScore": .integer(),
            "awayScore": .integer(),
            "status": .string(description: "Game status.", enumValues: ["scheduled", "live", "final", "postponed"]),
            "detail": .string(description: "For example \"3rd quarter\" or \"Final/OT\"."),
            "startDate": .string(description: "ISO 8601 date-time.")
        ], required: ["home", "away", "status"])),
        "standings": .array(items: .object(properties: [
            "team": teamSchema,
            "rank": .integer(),
            "wins": .integer(),
            "losses": .integer(),
            "ties": .integer()
        ], required: ["team", "rank", "wins", "losses"]))
    ], required: ["kind", "league"])

    public var tools: [ChatToolDefinition] {
        let description = provider == nil
            ? "Show a scoreboard, schedule, or standings card from results you provide."
            : "Look up and show scores, a schedule, or standings for a league or team."
        return [ChatToolDefinition(name: Self.toolName, description: description, parameters: provider == nil ? Self.payloadSchema : Self.querySchema)]
    }

    static func payload(from value: JSONValue) -> SportsPayload? {
        var normalized = CardArguments.withDefaults(value, ["games": [], "standings": []])
        normalized = CardArguments.mapArray(normalized, key: "games", CardArguments.withID)
        guard let payload = CardArguments.decode(SportsPayload.self, from: normalized),
              !(payload.games.isEmpty && payload.standings.isEmpty) else { return nil }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        let arguments = ToolArguments(argumentsJSON)
        let hasResults = arguments.value["games"] != nil || arguments.value["standings"] != nil
        if let provider, !hasResults, let league = arguments.string("league") {
            let kind = arguments.string("kind").flatMap(SportsPayload.Kind.init(rawValue:)) ?? .scoreboard
            do {
                let payload = try await provider.sports(for: SportsQuery(kind: kind, league: league, team: arguments.string("team"), date: arguments.date("date")))
                return .card(capabilityID: id, title: payload.title ?? payload.league, payload: payload, summary: Self.summary(payload))
            } catch {
                CardArguments.log.error("Sports lookup failed: \(error)")
                return .failure("Sports results couldn't be loaded right now. Try again later.")
            }
        }
        guard let payload = Self.payload(from: arguments.value) else {
            return .failure("The sports card needs a league and at least one game or standing.")
        }
        return .card(capabilityID: id, title: payload.title ?? payload.league, payload: payload, summary: Self.summary(payload))
    }

    static func summary(_ payload: SportsPayload) -> String {
        payload.kind == .standings
            ? CardText.count(payload.standings.count, "team", "teams")
            : CardText.count(payload.games.count, "game", "games")
    }
}

// MARK: - Products

public struct ProductCardCapability: ChatCapability {
    public static let toolName = "show_products"

    public let id = CapabilityID.productCard
    public let displayName = "Products"
    public let systemImage = "bag"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    static let schema: JSONSchemaValue = .object(properties: [
        "layout": .string(description: "single for one pick, comparison for two or three side by side, carousel for more.", enumValues: ["single", "comparison", "carousel"]),
        "title": .string(description: "Card title."),
        "products": .array(items: .object(properties: [
            "name": .string(description: "Product name."),
            "brand": .string(description: "Brand."),
            "price": .string(description: "Display price with currency, for example \"$129\"."),
            "rating": .number(description: "Average rating from 0 to 5."),
            "reviewCount": .integer(description: "Number of reviews."),
            "imageURL": webURLSchema,
            "url": webURLSchema,
            "highlights": .array(items: .string(), description: "Two to four short selling points.")
        ], required: ["name"]))
    ], required: ["products"])

    public var tools: [ChatToolDefinition] {
        [ChatToolDefinition(name: Self.toolName, description: "Show one product pick, a side-by-side comparison, or a carousel of products.", parameters: Self.schema)]
    }

    static func defaultLayout(productCount: Int) -> ProductCardPayload.Layout {
        switch productCount {
        case ...1: return .single
        case 2...3: return .comparison
        default: return .carousel
        }
    }

    static func payload(from argumentsJSON: String) -> ProductCardPayload? {
        let value = ToolArguments(argumentsJSON).value
        let count = value["products"]?.arrayValue?.count ?? 0
        var normalized = CardArguments.withDefaults(value, ["layout": .string(defaultLayout(productCount: count).rawValue)])
        normalized = CardArguments.mapArray(normalized, key: "products") { product in
            CardArguments.withDefaults(CardArguments.withID(product), ["highlights": []])
        }
        guard let payload = CardArguments.decode(ProductCardPayload.self, from: normalized), !payload.products.isEmpty else { return nil }
        return payload
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let payload = Self.payload(from: argumentsJSON) else {
            return .failure("The product card needs at least one product with a name.")
        }
        let title = payload.title ?? (payload.products.count == 1 ? payload.products[0].name : "Products")
        return .card(capabilityID: id, title: title, payload: payload, summary: CardText.count(payload.products.count, "product", "products"))
    }
}
