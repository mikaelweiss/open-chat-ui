import Foundation

// Shared Codable payloads produced by tools and rendered by opt-in capability modules.
// Keeping them in L0 lets transports, core, and renderers agree on one schema.

public struct ChartPayload: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case bar
        case line
        case area
        case scatter
    }

    public struct Point: Sendable, Hashable, Codable {
        /// Category label, or the formatted x value for numeric axes.
        public var label: String
        public var x: Double?
        public var y: Double

        public init(label: String, x: Double? = nil, y: Double) {
            self.label = label
            self.x = x
            self.y = y
        }
    }

    public struct Series: Sendable, Hashable, Codable, Identifiable {
        public var name: String
        public var points: [Point]

        public var id: String { name }

        public init(name: String, points: [Point]) {
            self.name = name
            self.points = points
        }
    }

    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var xAxisLabel: String?
    public var yAxisLabel: String?
    public var series: [Series]

    public init(kind: Kind, title: String, subtitle: String? = nil, xAxisLabel: String? = nil, yAxisLabel: String? = nil, series: [Series]) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.xAxisLabel = xAxisLabel
        self.yAxisLabel = yAxisLabel
        self.series = series
    }
}

public struct GeoCoordinate: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

public struct MapPayload: Sendable, Hashable, Codable {
    public struct Pin: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var title: String
        public var subtitle: String?
        public var coordinate: GeoCoordinate

        public init(id: String = UUID().uuidString, title: String, subtitle: String? = nil, coordinate: GeoCoordinate) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.coordinate = coordinate
        }
    }

    public var title: String
    public var center: GeoCoordinate?
    /// Visible span in degrees of latitude.
    public var spanDegrees: Double?
    public var pins: [Pin]

    public init(title: String, center: GeoCoordinate? = nil, spanDegrees: Double? = nil, pins: [Pin]) {
        self.title = title
        self.center = center
        self.spanDegrees = spanDegrees
        self.pins = pins
    }
}

public struct PlaceListPayload: Sendable, Hashable, Codable {
    public struct Place: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var name: String
        public var summary: String?
        public var category: String?
        public var address: String?
        public var coordinate: GeoCoordinate?
        public var rating: Double?
        public var imageURL: URL?
        public var websiteURL: URL?
        /// Short tags shown under the description, for example `["Fall colors", "Seasonal road"]`.
        public var highlights: [String]?

        public init(
            id: String = UUID().uuidString,
            name: String,
            summary: String? = nil,
            category: String? = nil,
            address: String? = nil,
            coordinate: GeoCoordinate? = nil,
            rating: Double? = nil,
            imageURL: URL? = nil,
            websiteURL: URL? = nil,
            highlights: [String]? = nil
        ) {
            self.id = id
            self.name = name
            self.summary = summary
            self.category = category
            self.address = address
            self.coordinate = coordinate
            self.rating = rating
            self.imageURL = imageURL
            self.websiteURL = websiteURL
            self.highlights = highlights
        }
    }

    public var title: String
    public var places: [Place]

    public init(title: String, places: [Place]) {
        self.title = title
        self.places = places
    }
}

public struct ImageCarouselPayload: Sendable, Hashable, Codable {
    public struct Image: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var url: URL
        public var caption: String?
        public var altText: String?
        public var sourceURL: URL?

        public init(id: String = UUID().uuidString, url: URL, caption: String? = nil, altText: String? = nil, sourceURL: URL? = nil) {
            self.id = id
            self.url = url
            self.caption = caption
            self.altText = altText
            self.sourceURL = sourceURL
        }
    }

    public var title: String?
    public var images: [Image]

    public init(title: String? = nil, images: [Image]) {
        self.title = title
        self.images = images
    }
}

public enum TemperatureUnit: String, Sendable, Hashable, Codable {
    case celsius
    case fahrenheit

    public var symbol: String {
        self == .celsius ? "°C" : "°F"
    }
}

public struct WeatherPayload: Sendable, Hashable, Codable {
    public struct Current: Sendable, Hashable, Codable {
        public var temperature: Double
        public var apparentTemperature: Double?
        public var condition: String
        /// SF Symbol name for the condition.
        public var symbolName: String
        public var high: Double?
        public var low: Double?
        public var humidity: Double?
        public var windSpeed: Double?

        public init(temperature: Double, apparentTemperature: Double? = nil, condition: String, symbolName: String, high: Double? = nil, low: Double? = nil, humidity: Double? = nil, windSpeed: Double? = nil) {
            self.temperature = temperature
            self.apparentTemperature = apparentTemperature
            self.condition = condition
            self.symbolName = symbolName
            self.high = high
            self.low = low
            self.humidity = humidity
            self.windSpeed = windSpeed
        }
    }

    public struct Hour: Sendable, Hashable, Codable {
        public var date: Date
        public var temperature: Double
        public var symbolName: String
        public var precipitationChance: Double?

        public init(date: Date, temperature: Double, symbolName: String, precipitationChance: Double? = nil) {
            self.date = date
            self.temperature = temperature
            self.symbolName = symbolName
            self.precipitationChance = precipitationChance
        }
    }

    public struct Day: Sendable, Hashable, Codable {
        public var date: Date
        public var high: Double
        public var low: Double
        public var symbolName: String
        public var precipitationChance: Double?

        public init(date: Date, high: Double, low: Double, symbolName: String, precipitationChance: Double? = nil) {
            self.date = date
            self.high = high
            self.low = low
            self.symbolName = symbolName
            self.precipitationChance = precipitationChance
        }
    }

    public var locationName: String
    public var unit: TemperatureUnit
    public var current: Current
    public var hourly: [Hour]
    public var daily: [Day]
    /// Attribution text required by some data sources.
    public var attribution: String?

    public init(locationName: String, unit: TemperatureUnit, current: Current, hourly: [Hour] = [], daily: [Day] = [], attribution: String? = nil) {
        self.locationName = locationName
        self.unit = unit
        self.current = current
        self.hourly = hourly
        self.daily = daily
        self.attribution = attribution
    }
}

public struct QuizPayload: Sendable, Hashable, Codable {
    public enum Mode: String, Sendable, Hashable, Codable {
        case quiz
        case flashcards
    }

    public struct Question: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var prompt: String
        public var choices: [String]
        public var correctIndex: Int
        public var hint: String?
        public var explanation: String?

        public init(id: String = UUID().uuidString, prompt: String, choices: [String], correctIndex: Int, hint: String? = nil, explanation: String? = nil) {
            self.id = id
            self.prompt = prompt
            self.choices = choices
            self.correctIndex = correctIndex
            self.hint = hint
            self.explanation = explanation
        }

        public func isCorrect(_ choiceIndex: Int) -> Bool {
            choices.indices.contains(choiceIndex) && choiceIndex == correctIndex
        }
    }

    public struct Flashcard: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var front: String
        public var back: String

        public init(id: String = UUID().uuidString, front: String, back: String) {
            self.id = id
            self.front = front
            self.back = back
        }
    }

    public var title: String
    public var defaultMode: Mode
    public var questions: [Question]
    public var flashcards: [Flashcard]

    public init(title: String, defaultMode: Mode = .quiz, questions: [Question] = [], flashcards: [Flashcard] = []) {
        self.title = title
        self.defaultMode = defaultMode
        self.questions = questions
        self.flashcards = flashcards
    }

    /// Number of correct answers given a map of question ID to chosen index.
    public func score(selections: [String: Int]) -> Int {
        questions.reduce(0) { total, question in
            guard let choice = selections[question.id] else { return total }
            return total + (question.isCorrect(choice) ? 1 : 0)
        }
    }
}

public struct StepCardPayload: Sendable, Hashable, Codable {
    public struct Step: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
        public var imageURL: URL?

        public init(id: String = UUID().uuidString, title: String, detail: String, imageURL: URL? = nil) {
            self.id = id
            self.title = title
            self.detail = detail
            self.imageURL = imageURL
        }
    }

    public var title: String
    public var steps: [Step]

    public init(title: String, steps: [Step]) {
        self.title = title
        self.steps = steps
    }
}

public struct LinkPreviewPayload: Sendable, Hashable, Codable {
    public var url: URL
    public var title: String
    public var snippet: String?
    public var siteName: String?
    public var imageURL: URL?

    public init(url: URL, title: String, snippet: String? = nil, siteName: String? = nil, imageURL: URL? = nil) {
        self.url = url
        self.title = title
        self.snippet = snippet
        self.siteName = siteName
        self.imageURL = imageURL
    }

    public var domain: String {
        guard let host = url.host() else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

public struct MessageDraftPayload: Sendable, Hashable, Codable {
    public enum Channel: String, Sendable, Hashable, Codable {
        case email
        case textMessage
    }

    public var channel: Channel
    /// Short description of the tone or strategy, shown as "Approach".
    public var approach: String?
    public var recipients: [String]
    public var subject: String?
    public var body: String

    public init(channel: Channel, approach: String? = nil, recipients: [String] = [], subject: String? = nil, body: String) {
        self.channel = channel
        self.approach = approach
        self.recipients = recipients
        self.subject = subject
        self.body = body
    }
}

public struct TranslationPayload: Sendable, Hashable, Codable {
    public var sourceText: String
    public var sourceLanguage: String
    public var translatedText: String
    public var targetLanguage: String
    public var pronunciation: String?

    public init(sourceText: String, sourceLanguage: String, translatedText: String, targetLanguage: String, pronunciation: String? = nil) {
        self.sourceText = sourceText
        self.sourceLanguage = sourceLanguage
        self.translatedText = translatedText
        self.targetLanguage = targetLanguage
        self.pronunciation = pronunciation
    }
}

public struct SportsPayload: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case scoreboard
        case schedule
        case standings
    }

    public struct Team: Sendable, Hashable, Codable {
        public var name: String
        public var abbreviation: String?
        public var logoURL: URL?

        public init(name: String, abbreviation: String? = nil, logoURL: URL? = nil) {
            self.name = name
            self.abbreviation = abbreviation
            self.logoURL = logoURL
        }
    }

    public struct Game: Sendable, Hashable, Codable, Identifiable {
        public enum Status: String, Sendable, Hashable, Codable {
            case scheduled
            case live
            case final
            case postponed
        }

        public var id: String
        public var home: Team
        public var away: Team
        public var homeScore: Int?
        public var awayScore: Int?
        public var status: Status
        public var detail: String?
        public var startDate: Date?

        public init(id: String = UUID().uuidString, home: Team, away: Team, homeScore: Int? = nil, awayScore: Int? = nil, status: Status, detail: String? = nil, startDate: Date? = nil) {
            self.id = id
            self.home = home
            self.away = away
            self.homeScore = homeScore
            self.awayScore = awayScore
            self.status = status
            self.detail = detail
            self.startDate = startDate
        }
    }

    public struct Standing: Sendable, Hashable, Codable, Identifiable {
        public var team: Team
        public var rank: Int
        public var wins: Int
        public var losses: Int
        public var ties: Int?

        public var id: String { team.name }

        public init(team: Team, rank: Int, wins: Int, losses: Int, ties: Int? = nil) {
            self.team = team
            self.rank = rank
            self.wins = wins
            self.losses = losses
            self.ties = ties
        }
    }

    public var kind: Kind
    public var league: String
    public var title: String?
    public var games: [Game]
    public var standings: [Standing]

    public init(kind: Kind, league: String, title: String? = nil, games: [Game] = [], standings: [Standing] = []) {
        self.kind = kind
        self.league = league
        self.title = title
        self.games = games
        self.standings = standings
    }
}

public struct ProductCardPayload: Sendable, Hashable, Codable {
    public enum Layout: String, Sendable, Hashable, Codable {
        case single
        case comparison
        case carousel
    }

    public struct Product: Sendable, Hashable, Codable, Identifiable {
        public var id: String
        public var name: String
        public var brand: String?
        /// Display price including currency, for example "$129".
        public var price: String?
        public var rating: Double?
        public var reviewCount: Int?
        public var imageURL: URL?
        public var url: URL?
        public var highlights: [String]

        public init(id: String = UUID().uuidString, name: String, brand: String? = nil, price: String? = nil, rating: Double? = nil, reviewCount: Int? = nil, imageURL: URL? = nil, url: URL? = nil, highlights: [String] = []) {
            self.id = id
            self.name = name
            self.brand = brand
            self.price = price
            self.rating = rating
            self.reviewCount = reviewCount
            self.imageURL = imageURL
            self.url = url
            self.highlights = highlights
        }
    }

    public var layout: Layout
    public var title: String?
    public var products: [Product]

    public init(layout: Layout, title: String? = nil, products: [Product]) {
        self.layout = layout
        self.title = title
        self.products = products
    }
}

public struct ReminderActionPayload: Sendable, Hashable, Codable {
    public enum Action: String, Sendable, Hashable, Codable {
        case create
        case complete
        case list
    }

    public var action: Action
    public var title: String?
    public var notes: String?
    public var dueDate: Date?
    public var listName: String?
    /// 0 means no priority, 1 is highest, 9 is lowest, matching EventKit.
    public var priority: Int?

    public init(action: Action, title: String? = nil, notes: String? = nil, dueDate: Date? = nil, listName: String? = nil, priority: Int? = nil) {
        self.action = action
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.listName = listName
        self.priority = priority
    }
}

public struct CalendarActionPayload: Sendable, Hashable, Codable {
    public enum Action: String, Sendable, Hashable, Codable {
        case create
        case list
        case delete
    }

    public var action: Action
    public var title: String?
    public var startDate: Date?
    public var endDate: Date?
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var calendarName: String?

    public init(action: Action, title: String? = nil, startDate: Date? = nil, endDate: Date? = nil, isAllDay: Bool = false, location: String? = nil, notes: String? = nil, calendarName: String? = nil) {
        self.action = action
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.calendarName = calendarName
    }
}

public struct InteractiveWidgetPayload: Sendable, Hashable, Codable {
    public var title: String
    /// Self-contained HTML rendered in a sandboxed web view.
    public var html: String
    public var initialHeight: Double
    public var allowsFollowUp: Bool

    public init(title: String, html: String, initialHeight: Double = 320, allowsFollowUp: Bool = true) {
        self.title = title
        self.html = html
        self.initialHeight = initialHeight
        self.allowsFollowUp = allowsFollowUp
    }
}

public struct ArtifactPayload: Sendable, Hashable, Codable {
    public enum ContentType: String, Sendable, Hashable, Codable {
        case html
        case markdown
        case code
        case svg
    }

    public var title: String
    public var contentType: ContentType
    public var content: String
    public var language: String?

    public init(title: String, contentType: ContentType, content: String, language: String? = nil) {
        self.title = title
        self.contentType = contentType
        self.content = content
        self.language = language
    }
}

public struct FilePayload: Sendable, Hashable, Codable {
    public var filename: String
    public var mimeType: String
    /// Base64-encoded file contents.
    public var base64Data: String?
    public var url: URL?

    public init(filename: String, mimeType: String, base64Data: String? = nil, url: URL? = nil) {
        self.filename = filename
        self.mimeType = mimeType
        self.base64Data = base64Data
        self.url = url
    }

    public var data: Data? {
        base64Data.flatMap { Data(base64Encoded: $0) }
    }

    public var byteCount: Int? {
        data?.count
    }

    public var fileExtension: String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return "" }
        return String(filename[filename.index(after: dot)...]).lowercased()
    }
}
