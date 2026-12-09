import Foundation
import OpenChatModels

// Pure logic behind the card views, kept free of SwiftUI so it can be tested directly.

/// Small text helpers shared by the cards.
public enum CardText {
    /// "1 step", "3 steps".
    public static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        "\(value) \(value == 1 ? singular : plural)"
    }

    /// Host name without a leading `www.`, or the full URL when there is no host.
    public static func domain(of url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && url.host() != nil
    }

    /// Site icon location for a domain, used as a small badge on link previews.
    public static func faviconURL(for url: URL) -> URL? {
        guard isWebURL(url), let host = url.host() else { return nil }
        return URL(string: "https://\(host)/favicon.ico")
    }
}

// MARK: - Recipes

public enum RecipeText {
    /// "Serves 4 · 3 steps".
    public static func servingsAndSteps(_ recipe: RecipePayload) -> String {
        "Serves \(recipe.servings) · " + CardText.count(recipe.steps.count, "step", "steps")
    }

    /// "6 ingredients".
    public static func ingredientCount(_ recipe: RecipePayload) -> String {
        CardText.count(recipe.ingredients.count, "ingredient", "ingredients")
    }

    /// The first few ingredient names, for the summary row on the card.
    public static func ingredientPreview(_ recipe: RecipePayload, limit: Int = 4) -> String {
        let names = recipe.ingredients.prefix(limit).map(\.name)
        var text = names.joined(separator: ", ")
        if recipe.ingredients.count > limit {
            text += ", and more"
        }
        return text
    }

    /// Quantity and unit column, for example "1 1/2 cup". Empty for "to taste" ingredients.
    public static func quantityText(_ ingredient: RecipeIngredient) -> String {
        guard let quantity = ingredient.quantity else { return "" }
        var text = RecipeScaler.formatQuantity(quantity, unit: ingredient.unit)
        if let unit = ingredient.unit {
            text += " " + unit.abbreviation
        }
        return text
    }

    /// Ingredient name with its note, for example "garlic cloves (thinly sliced)".
    public static func nameText(_ ingredient: RecipeIngredient) -> String {
        guard let note = ingredient.note, !note.isEmpty else { return ingredient.name }
        return "\(ingredient.name) (\(note))"
    }

    /// The measurement system most of the recipe's units already use. Ties go to US.
    public static func preferredSystem(for recipe: RecipePayload) -> MeasurementSystem {
        let units = recipe.ingredients.compactMap(\.unit)
        let metric = units.filter { $0.system == .metric }.count
        return metric > units.count - metric ? .metric : .us
    }

    /// Plain-text copy of the recipe as currently scaled and converted.
    public static func plainText(_ recipe: RecipePayload) -> String {
        var lines: [String] = [recipe.title, "Serves \(recipe.servings)", "", "Ingredients"]
        lines += recipe.ingredients.map { "- " + RecipeScaler.displayText(for: $0) }
        lines += ["", "Steps"]
        lines += recipe.steps.enumerated().map { index, step in "\(index + 1). \(step.text)" }
        if let summary = recipe.summary, !summary.isEmpty {
            lines += ["", "Notes", summary]
        }
        return lines.joined(separator: "\n")
    }
}

/// A pausable countdown measured against wall-clock dates, so it stays correct while the view redraws.
public struct CountdownTimer: Sendable, Hashable {
    public let duration: TimeInterval
    public private(set) var elapsedBeforeStart: TimeInterval = 0
    public private(set) var startedAt: Date?

    public init(duration: TimeInterval) {
        self.duration = max(0, duration)
    }

    public var isRunning: Bool { startedAt != nil }

    /// Whether the timer has been started or has time on it.
    public var hasProgress: Bool { startedAt != nil || elapsedBeforeStart > 0 }

    public func elapsed(at date: Date) -> TimeInterval {
        let running = startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return min(duration, elapsedBeforeStart + running)
    }

    public func remaining(at date: Date) -> TimeInterval {
        max(0, duration - elapsed(at: date))
    }

    public func isFinished(at date: Date) -> Bool {
        remaining(at: date) <= 0
    }

    public mutating func start(at date: Date) {
        guard startedAt == nil, !isFinished(at: date) else { return }
        startedAt = date
    }

    public mutating func pause(at date: Date) {
        guard startedAt != nil else { return }
        elapsedBeforeStart = elapsed(at: date)
        startedAt = nil
    }

    public mutating func reset() {
        elapsedBeforeStart = 0
        startedAt = nil
    }
}

public enum CountdownFormatter {
    /// "9:59" or "1:02:03". Partial seconds round up so the display reaches "0:00" only when done.
    public static func string(seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded(.up))) : 0
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - Quizzes

/// Answers, position, and results for the Quiz side of a quiz card.
public struct QuizProgress: Sendable, Hashable {
    public let questions: [QuizPayload.Question]
    public private(set) var selections: [String: Int]
    public private(set) var currentIndex: Int
    public private(set) var revealedHints: Set<String>
    public private(set) var isShowingResults: Bool

    public init(questions: [QuizPayload.Question]) {
        self.questions = questions
        selections = [:]
        currentIndex = 0
        revealedHints = []
        isShowingResults = false
    }

    /// Restores saved progress, dropping answers that no longer match a question.
    public init(questions: [QuizPayload.Question], state: JSONValue?) {
        self.init(questions: questions)
        guard let state else { return }
        if let saved = state["selections"]?.objectValue {
            for question in questions {
                if let choice = saved[question.id]?.intValue, question.choices.indices.contains(choice) {
                    selections[question.id] = choice
                }
            }
        }
        if let index = state["index"]?.intValue, !questions.isEmpty {
            currentIndex = min(max(index, 0), questions.count - 1)
        }
        if state["results"]?.boolValue == true, answeredCount == questions.count, !questions.isEmpty {
            isShowingResults = true
        }
    }

    public var jsonValue: JSONValue {
        .object([
            "selections": .object(selections.mapValues { .number(Double($0)) }),
            "index": .number(Double(currentIndex)),
            "results": .bool(isShowingResults)
        ])
    }

    public var current: QuizPayload.Question? {
        questions.indices.contains(currentIndex) ? questions[currentIndex] : nil
    }

    public var isLast: Bool { currentIndex >= questions.count - 1 }

    /// "Question 1 of 3".
    public var positionText: String { "Question \(currentIndex + 1) of \(questions.count)" }

    public func selection(for question: QuizPayload.Question) -> Int? {
        selections[question.id]
    }

    public var isCurrentAnswered: Bool {
        current.map { selections[$0.id] != nil } ?? false
    }

    /// The first answer counts. Later taps on the same question are ignored.
    public mutating func select(_ choice: Int) {
        guard let question = current, selections[question.id] == nil, question.choices.indices.contains(choice) else { return }
        selections[question.id] = choice
    }

    public mutating func revealHint() {
        guard let question = current, question.hint != nil else { return }
        revealedHints.insert(question.id)
    }

    public func isHintRevealed(for question: QuizPayload.Question) -> Bool {
        revealedHints.contains(question.id)
    }

    public mutating func goNext() {
        guard isCurrentAnswered, !isLast else { return }
        currentIndex += 1
    }

    public mutating func showResults() {
        guard isLast, isCurrentAnswered else { return }
        isShowingResults = true
    }

    public mutating func reset() {
        self = QuizProgress(questions: questions)
    }

    public var answeredCount: Int {
        questions.filter { selections[$0.id] != nil }.count
    }

    public var correctCount: Int {
        questions.filter { question in selections[question.id].map(question.isCorrect) ?? false }.count
    }

    public var incorrectCount: Int { answeredCount - correctCount }

    /// Whole-number percent of all questions answered correctly.
    public var percentCorrect: Int {
        guard !questions.isEmpty else { return 0 }
        return Int((Double(correctCount) / Double(questions.count) * 100).rounded())
    }
}

/// Position in a step walkthrough or flashcard deck, always within bounds.
public struct StepNavigator: Sendable, Hashable {
    public let count: Int
    public private(set) var index: Int

    public init(count: Int, index: Int = 0) {
        self.count = max(0, count)
        self.index = 0
        select(index)
    }

    public var canGoBack: Bool { index > 0 }
    public var canGoNext: Bool { index < count - 1 }

    public mutating func back() { select(index - 1) }
    public mutating func next() { select(index + 1) }

    public mutating func select(_ newIndex: Int) {
        index = count == 0 ? 0 : min(max(newIndex, 0), count - 1)
    }

    /// "Step 2 of 5".
    public var positionText: String { "Step \(index + 1) of \(count)" }
}

// MARK: - Weather

/// Sky style for the weather card, chosen from the condition's SF Symbol name.
public enum WeatherSky: String, Sendable, Hashable, CaseIterable {
    case clear
    case partlyCloudy
    case cloudy
    case rain
    case snow
    case storm
    case fog
    case night

    public init(symbolName: String) {
        let name = symbolName.lowercased()
        if name.contains("bolt") {
            self = .storm
        } else if name.contains("snow") || name.contains("sleet") || name.contains("hail") {
            self = .snow
        } else if name.contains("rain") || name.contains("drizzle") {
            self = .rain
        } else if name.contains("fog") || name.contains("haze") || name.contains("smoke") {
            self = .fog
        } else if name.contains("moon") {
            self = .night
        } else if name.contains("cloud.sun") {
            self = .partlyCloudy
        } else if name.contains("cloud") {
            self = .cloudy
        } else if name.contains("sun") {
            self = .clear
        } else {
            self = .cloudy
        }
    }

    /// Sky tint for each condition. The card blends it into the theme's own colors, so host themes
    /// still set the overall tone; this palette only shifts the hue toward the weather.
    public var tint: RGBAColor {
        switch self {
        case .clear: return .hex("#4A8FD9")
        case .partlyCloudy: return .hex("#5F86B0")
        case .cloudy: return .hex("#76838F")
        case .rain: return .hex("#4B5B70")
        case .snow: return .hex("#9FB1C4")
        case .storm: return .hex("#3B3F57")
        case .fog: return .hex("#858B92")
        case .night: return .hex("#26345A")
        }
    }

    /// Top and bottom gradient stops for a theme.
    public func gradient(for theme: ChatTheme) -> (top: RGBAColor, bottom: RGBAColor) {
        (
            top: theme.colors.userBubble.blended(toward: tint, amount: 0.7),
            bottom: theme.colors.surface.blended(toward: tint, amount: 0.3)
        )
    }
}

extension RGBAColor {
    /// Linear blend toward `other`; mirrors the UI layer helper so this file stays SwiftUI-free.
    fileprivate func blended(toward other: RGBAColor, amount: Double) -> RGBAColor {
        let t = min(max(amount, 0), 1)
        return RGBAColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }
}

public enum WeatherText {
    /// "18°".
    public static func temperature(_ value: Double) -> String {
        guard value.isFinite else { return "--" }
        return "\(Int(value.rounded()))°"
    }

    /// "H:20°  L:13°", or `nil` when either is missing.
    public static func highLow(_ current: WeatherPayload.Current) -> String? {
        guard let high = current.high, let low = current.low else { return nil }
        return "H:\(temperature(high))  L:\(temperature(low))"
    }
}

// MARK: - Sports

public enum SportsText {
    public enum Side: Sendable, Hashable {
        case home
        case away
    }

    /// Status line for games that don't need a date, for example "Live · 3rd quarter" or "Final".
    /// Returns `nil` for scheduled games so the view can format the start time.
    public static func status(_ game: SportsPayload.Game) -> String? {
        switch game.status {
        case .live:
            if let detail = game.detail, !detail.isEmpty { return "Live · \(detail)" }
            return "Live"
        case .final:
            if let detail = game.detail, !detail.isEmpty { return detail }
            return "Final"
        case .postponed:
            return "Postponed"
        case .scheduled:
            return game.startDate == nil ? (game.detail ?? "Scheduled") : nil
        }
    }

    /// The winning side of a finished game, or `nil` for ties, unfinished games, or missing scores.
    public static func winner(_ game: SportsPayload.Game) -> Side? {
        guard game.status == .final, let home = game.homeScore, let away = game.awayScore, home != away else { return nil }
        return home > away ? .home : .away
    }

    public static func shortName(_ team: SportsPayload.Team) -> String {
        if let abbreviation = team.abbreviation, !abbreviation.isEmpty { return abbreviation }
        return team.name
    }

    /// "LKL at HCH".
    public static func matchup(_ game: SportsPayload.Game) -> String {
        "\(shortName(game.away)) at \(shortName(game.home))"
    }
}

// MARK: - Products

public enum RatingStars {
    /// SF Symbol names for a star rating, rounded to the nearest half star.
    public static func symbols(for rating: Double, outOf maximum: Int = 5) -> [String] {
        let clamped = rating.isFinite ? min(max(rating, 0), Double(maximum)) : 0
        let halves = Int((clamped * 2).rounded())
        return (0..<max(maximum, 0)).map { index in
            let filledHalves = halves - index * 2
            if filledHalves >= 2 { return "star.fill" }
            if filledHalves == 1 { return "star.leadinghalf.filled" }
            return "star"
        }
    }

    /// "4.6 out of 5, 1,820 reviews" for VoiceOver.
    public static func accessibilityText(rating: Double, reviewCount: Int?) -> String {
        var text = String(format: "%.1f out of 5", rating)
        if let reviewCount {
            text += ", " + CardText.count(reviewCount, "review", "reviews")
        }
        return text
    }
}

// MARK: - Message drafts

public enum MessageDraftText {
    public static func channelTitle(_ channel: MessageDraftPayload.Channel) -> String {
        channel == .email ? "Email" : "Text"
    }

    public static func sendTitle(_ channel: MessageDraftPayload.Channel) -> String {
        channel == .email ? "Send email" : "Send text"
    }

    /// Text placed on the clipboard or in the share sheet: subject line (email only) and body.
    public static func shareText(_ draft: MessageDraftPayload) -> String {
        guard draft.channel == .email, let subject = draft.subject, !subject.isEmpty else { return draft.body }
        return "Subject: \(subject)\n\n\(draft.body)"
    }
}
