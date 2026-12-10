import Foundation
import OpenChatModels

/// Deterministic fixtures for every `--scenario` in `docs/harness.md`.
///
/// IDs and dates are fixed so screenshots and tests are reproducible.
public enum MockScenario: String, CaseIterable, Sendable {
    case empty
    case incognito
    case activeThread = "active-thread"
    case cameraDrawer = "camera-drawer"
    case photosDrawer = "photos-drawer"
    case allCards = "all-cards"
    case toolApproval = "tool-approval"
    case artifactsAndFiles = "artifacts-and-files"
    case workspaceShell = "workspace-shell"

    public enum ComposerDrawer: String, Sendable {
        case camera
        case photos
    }

    public var seedConversations: [ChatConversation] {
        switch self {
        case .empty, .cameraDrawer, .photosDrawer:
            return []
        case .incognito:
            return [Fixtures.incognitoConversation]
        case .activeThread:
            return [Fixtures.activeThreadConversation]
        case .allCards:
            return [Fixtures.allCardsConversation]
        case .toolApproval:
            return [Fixtures.toolApprovalConversation]
        case .artifactsAndFiles:
            return [Fixtures.artifactsConversation]
        case .workspaceShell:
            return Fixtures.workspaceConversations
        }
    }

    public var seedProjects: [ChatProject] {
        self == .workspaceShell ? Fixtures.workspaceProjects : []
    }

    public var selectedConversationID: UUID? {
        switch self {
        case .empty, .cameraDrawer, .photosDrawer, .workspaceShell: return nil
        default: return seedConversations.first?.id
        }
    }

    public var isIncognito: Bool {
        self == .incognito
    }

    public var isSidebarOpen: Bool {
        self == .workspaceShell
    }

    public var openDrawer: ComposerDrawer? {
        switch self {
        case .cameraDrawer: return .camera
        case .photosDrawer: return .photos
        default: return nil
        }
    }

    public var draftAttachments: [ChatAttachment] {
        guard self == .photosDrawer else { return [] }
        return [
            ChatAttachment(id: Fixtures.uuid(901), kind: .image, filename: "Photo 1.png", mimeType: "image/png", data: Fixtures.tinyPNG),
            ChatAttachment(id: Fixtures.uuid(902), kind: .image, filename: "Photo 2.png", mimeType: "image/png", data: Fixtures.tinyPNG)
        ]
    }

    /// Replies the mock transport plays back for the next messages sent in this scenario.
    public var replySteps: [MockTransport.Step] {
        switch self {
        case .empty, .cameraDrawer, .photosDrawer, .workspaceShell:
            return [.events(MockTransport.textReply("Sure. Tell me a bit more about what you have in mind, and I'll help you get started."))]
        case .incognito:
            return [.events(MockTransport.textReply("Got it. This chat won't be saved to your history."))]
        case .activeThread:
            return [.events(MockTransport.reasoningReply(
                summary: "The person wants a follow-up example, so I'll keep it short and reuse the merge function.",
                text: "You can call it like this:\n\n```swift\nlet sorted = mergeSort([5, 2, 9, 1])\nprint(sorted) // [1, 2, 5, 9]\n```\n"
            ))]
        case .allCards:
            var events: [ChatStreamEvent] = [.responseStarted(responseID: nil, model: "mock")]
            events += MockTransport.chunked("Here's the weather card again with the latest numbers.").map { .textDelta(itemID: "msg_cards_reply", delta: $0) }
            if let weather = Fixtures.cardArtifacts.first(where: { $0.capabilityID == CapabilityID.weather }) {
                var refreshed = weather
                refreshed.id = "art_weather_refresh"
                events.append(.artifact(refreshed))
            }
            events.append(.completed(responseID: nil, finishReason: .stop))
            return [.events(events)]
        case .toolApproval:
            return [
                .events(MockTransport.toolCallReply(
                    [(name: "delete_reminder", arguments: #"{"title":"Call the dentist"}"#)],
                    preamble: "I'll delete that reminder for you."
                )),
                .events(MockTransport.textReply("Done. I deleted the reminder \"Call the dentist.\""))
            ]
        case .artifactsAndFiles:
            var events: [ChatStreamEvent] = [.responseStarted(responseID: nil, model: "mock")]
            events += MockTransport.chunked("I updated the streak calculator.").map { .textDelta(itemID: "msg_widget_reply", delta: $0) }
            var widget = Fixtures.widgetArtifact
            widget.id = "art_widget_refresh"
            events.append(.artifact(widget))
            events.append(.completed(responseID: nil, finishReason: .stop))
            return [.events(events)]
        }
    }
}

extension MockTransport {
    /// A transport scripted with the replies for a Harness scenario.
    public convenience init(scenario: MockScenario, eventDelay: Duration = .zero, fallbackText: String = "This is a sample response.") {
        self.init(steps: scenario.replySteps, eventDelay: eventDelay, fallbackText: fallbackText)
    }
}

enum Fixtures {
    static func uuid(_ value: Int) -> UUID {
        let suffix = String(value, radix: 16)
        let padded = String(repeating: "0", count: max(0, 12 - suffix.count)) + suffix
        return UUID(uuidString: "0C0FFEE0-0000-4000-8000-\(padded)") ?? UUID()
    }

    /// 2026-11-30 17:00:00 UTC.
    static let referenceDate = Date(timeIntervalSince1970: 1_796_058_000)

    static func date(minutesAgo: Double) -> Date {
        referenceDate.addingTimeInterval(-minutesAgo * 60)
    }

    static let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==") ?? Data()

    static func url(_ string: String) -> URL {
        URL(string: string) ?? URL(fileURLWithPath: "/")
    }

    static func user(_ id: String, _ text: String, minutesAgo: Double) -> ChatItem {
        .message(MessageItem(id: id, role: .user, text: text, createdAt: date(minutesAgo: minutesAgo)))
    }

    static func assistant(_ id: String, _ text: String, minutesAgo: Double) -> ChatItem {
        .message(MessageItem(id: id, role: .assistant, parts: [.text(text)], createdAt: date(minutesAgo: minutesAgo), finishReason: .stop, modelID: "mock"))
    }

    static func payloadJSON<T: Encodable>(_ payload: T) -> JSONValue {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload), let value = JSONValue.parse(data) else { return .null }
        return value
    }

    static func card<T: Encodable>(_ id: String, _ capabilityID: String, _ title: String, _ payload: T, minutesAgo: Double = 1) -> ArtifactItem {
        let json = payloadJSON(payload)
        return ArtifactItem(
            id: id,
            kind: .inlineWidget,
            title: title,
            mimeType: "application/json",
            storage: .inline(json.jsonString()),
            capabilityID: capabilityID,
            payload: json,
            createdAt: date(minutesAgo: minutesAgo)
        )
    }

    // MARK: - Incognito

    static let incognitoConversation = ChatConversation(
        id: uuid(1),
        title: "Gift ideas",
        items: [
            user("msg_incog_user", "What's a thoughtful gift for a friend who just started running?", minutesAgo: 2),
            assistant("msg_incog_reply", "A few ideas that runners tend to appreciate:\n\n- A pair of good running socks\n- A small armband or belt for their phone\n- A gift card for a local running store\n\nIf you know their usual distance, I can narrow it down.", minutesAgo: 1)
        ],
        createdAt: date(minutesAgo: 2),
        updatedAt: date(minutesAgo: 1),
        isIncognito: true
    )

    // MARK: - Active thread

    static let activeThreadReply = #"""
    Here's how the three common sorting approaches compare.

    | Algorithm | Average | Worst case | Stable |
    | :--- | :---: | :---: | :---: |
    | Merge sort | $O(n \log n)$ | $O(n \log n)$ | Yes |
    | Quicksort | $O(n \log n)$ | $O(n^2)$ | No |
    | Insertion sort | $O(n^2)$ | $O(n^2)$ | Yes |

    Merge sort splits the array in half at each step, so its running time follows

    $$T(n) = 2T\left(\frac{n}{2}\right) + O(n)$$

    which works out to $O(n \log n)$. Here's a simple version in Swift:

    ```swift
    func mergeSort<T: Comparable>(_ array: [T]) -> [T] {
        guard array.count > 1 else { return array }
        let middle = array.count / 2
        let left = mergeSort(Array(array[..<middle]))
        let right = mergeSort(Array(array[middle...]))
        return merge(left, right)
    }

    func merge<T: Comparable>(_ left: [T], _ right: [T]) -> [T] {
        var result: [T] = []
        result.reserveCapacity(left.count + right.count)
        var i = 0, j = 0
        while i < left.count && j < right.count {
            if left[i] <= right[j] {
                result.append(left[i]); i += 1
            } else {
                result.append(right[j]); j += 1
            }
        }
        return result + left[i...] + right[j...]
    }
    ```

    Use merge sort when you need a stable sort with predictable performance.
    """#

    static let activeThreadConversation = ChatConversation(
        id: uuid(2),
        title: "Comparing sorting algorithms",
        items: [
            user("msg_thread_user_1", "Which sorting algorithm should I use for a list of about 10,000 items?", minutesAgo: 12),
            assistant("msg_thread_reply_1", "For 10,000 items, any $O(n \\log n)$ algorithm will be fast. The built-in `sorted()` is usually the best choice. Want a comparison of the common options?", minutesAgo: 11),
            user("msg_thread_user_2", "Yes, compare them and show me merge sort in Swift.", minutesAgo: 6),
            .reasoning(ReasoningItem(
                id: "rs_thread_1",
                summary: ["The person wants a comparison table and a Swift example. I'll cover average and worst-case complexity, stability, and the recurrence for merge sort."],
                status: .completed,
                startedAt: date(minutesAgo: 6),
                completedAt: date(minutesAgo: 5.8)
            )),
            .toolCall(ToolCallItem(
                id: "fc_thread_search",
                callID: "call_thread_search",
                name: "search_docs",
                argumentsJSON: #"{"query":"Swift sort stability"}"#,
                displayTitle: "Searched the docs"
            )),
            .toolResult(ToolResultItem(
                id: "tr_thread_search",
                callID: "call_thread_search",
                name: "search_docs",
                output: #"{"source":"Swift standard library","finding":"sort() is not guaranteed to be stable"}"#,
                createdAt: date(minutesAgo: 5.75)
            )),
            assistant("msg_thread_reply_2", activeThreadReply, minutesAgo: 5.7)
        ],
        createdAt: date(minutesAgo: 12),
        updatedAt: date(minutesAgo: 5.7),
        modelID: "mock",
        reasoningEffort: .medium
    )

    // MARK: - All cards

    static let cardArtifacts: [ArtifactItem] = [
        card("art_chart", CapabilityID.chart, "Monthly rainfall", ChartPayload(
            kind: .bar,
            title: "Monthly rainfall",
            subtitle: "Seattle, in inches",
            xAxisLabel: "Month",
            yAxisLabel: "Inches",
            series: [ChartPayload.Series(name: "2025", points: [
                .init(label: "Jan", y: 5.6), .init(label: "Feb", y: 3.5), .init(label: "Mar", y: 3.7),
                .init(label: "Apr", y: 2.7), .init(label: "May", y: 1.9), .init(label: "Jun", y: 1.6)
            ])]
        )),
        card("art_map", CapabilityID.map, "Coffee near Pike Place", MapPayload(
            title: "Coffee near Pike Place",
            center: GeoCoordinate(latitude: 47.6097, longitude: -122.3422),
            spanDegrees: 0.01,
            pins: [
                .init(id: "pin_1", title: "Harbor Roasters", subtitle: "Open until 6 PM", coordinate: GeoCoordinate(latitude: 47.6094, longitude: -122.3418)),
                .init(id: "pin_2", title: "Market Street Coffee", subtitle: "Open until 8 PM", coordinate: GeoCoordinate(latitude: 47.6102, longitude: -122.3430))
            ]
        )),
        card("art_recipe", CapabilityID.recipe, "Lemon garlic pasta", RecipePayload(
            title: "Lemon garlic pasta",
            summary: "A quick weeknight pasta with lemon, garlic, and parmesan.",
            servings: 4,
            prepMinutes: 10,
            cookMinutes: 15,
            imageURL: url("https://example.com/images/pasta.jpg"),
            ingredients: [
                .init(id: "ing_1", name: "spaghetti", quantity: 450, unit: .gram),
                .init(id: "ing_2", name: "olive oil", quantity: 3, unit: .tablespoon),
                .init(id: "ing_3", name: "garlic cloves", quantity: 4, note: "thinly sliced"),
                .init(id: "ing_4", name: "lemon juice", quantity: 0.25, unit: .cup),
                .init(id: "ing_5", name: "grated parmesan", quantity: 1, unit: .cup),
                .init(id: "ing_6", name: "salt", note: "to taste")
            ],
            steps: [
                .init(id: "step_1", text: "Cook the spaghetti in salted water until al dente.", timerSeconds: 600),
                .init(id: "step_2", text: "Warm the olive oil and garlic over medium heat until fragrant.", timerSeconds: 120),
                .init(id: "step_3", text: "Toss the pasta with the garlic oil, lemon juice, and parmesan.")
            ]
        )),
        card("art_weather", CapabilityID.weather, "Weather in Lisbon", WeatherPayload(
            locationName: "Lisbon",
            unit: .celsius,
            current: .init(temperature: 18, apparentTemperature: 17, condition: "Partly cloudy", symbolName: "cloud.sun", high: 20, low: 13, humidity: 0.64, windSpeed: 14),
            hourly: (0..<6).map { hour in
                .init(date: referenceDate.addingTimeInterval(Double(hour) * 3_600), temperature: 18 + Double(hour % 3), symbolName: hour < 3 ? "cloud.sun" : "sun.max", precipitationChance: 0.1)
            },
            daily: (0..<5).map { day in
                .init(date: referenceDate.addingTimeInterval(Double(day) * 86_400), high: 20 - Double(day % 2), low: 13, symbolName: "sun.max", precipitationChance: 0.05)
            },
            attribution: "Sample data"
        )),
        card("art_places", CapabilityID.placeList, "Places to visit", PlaceListPayload(title: "Places to visit", places: [
            .init(id: "place_1", name: "Waterfront Park", summary: "Views of the bay and a short walking path.", category: "Park", address: "1401 Alaskan Way", coordinate: GeoCoordinate(latitude: 47.6075, longitude: -122.3425), rating: 4.6, imageURL: url("https://example.com/images/park.jpg"), highlights: ["Bay views", "Easy walk"]),
            .init(id: "place_2", name: "City Art Museum", summary: "Rotating exhibits and a sculpture garden.", category: "Museum", address: "1300 1st Ave", rating: 4.7, websiteURL: url("https://example.com/museum"), highlights: ["Sculpture garden", "Open late Thursdays"])
        ])),
        card("art_images", CapabilityID.imageCarousel, "Northern lights", ImageCarouselPayload(title: "Northern lights", images: [
            .init(id: "img_1", url: url("https://example.com/images/aurora-1.jpg"), caption: "Green aurora over a lake", altText: "Green light across the night sky above a lake"),
            .init(id: "img_2", url: url("https://example.com/images/aurora-2.jpg"), caption: "Aurora above a cabin", altText: "Purple and green light above a snowy cabin")
        ])),
        card("art_quiz", CapabilityID.quiz, "Solar system quiz", QuizPayload(
            title: "Solar system quiz",
            questions: [
                .init(id: "q_1", prompt: "Which planet is closest to the Sun?", choices: ["Venus", "Mercury", "Mars"], correctIndex: 1, hint: "It's also the smallest planet.", explanation: "Mercury orbits closest to the Sun."),
                .init(id: "q_2", prompt: "Which planet has the most known moons?", choices: ["Saturn", "Jupiter", "Neptune"], correctIndex: 0, explanation: "Saturn has the most confirmed moons.")
            ],
            flashcards: [
                .init(id: "fc_1", front: "Largest planet", back: "Jupiter"),
                .init(id: "fc_2", front: "Hottest planet", back: "Venus")
            ]
        )),
        card("art_steps", CapabilityID.stepCards, "Change a bike tire", StepCardPayload(title: "Change a bike tire", steps: [
            .init(id: "s_1", title: "Remove the wheel", detail: "Open the brake and quick-release lever, then pull the wheel out."),
            .init(id: "s_2", title: "Take off the tire", detail: "Use tire levers to lift one side of the tire over the rim."),
            .init(id: "s_3", title: "Replace the tube", detail: "Insert the new tube, inflate it slightly, and seat the tire.")
        ])),
        card("art_link", CapabilityID.linkPreview, "Beginner's guide to sourdough", LinkPreviewPayload(
            url: url("https://www.example.com/sourdough-guide"),
            title: "Beginner's guide to sourdough",
            snippet: "Everything you need to bake your first loaf, from starter to shaping.",
            siteName: "Example Kitchen"
        )),
        card("art_draft", CapabilityID.messageDraft, "Email to landlord", MessageDraftPayload(
            channel: .email,
            approach: "Polite and specific, with a clear request",
            recipients: ["landlord@example.com"],
            subject: "Kitchen faucet repair",
            body: "Hi Sam,\n\nThe kitchen faucet has been leaking since Monday. Could someone take a look this week? I'm home after 4 PM.\n\nThanks,\nAlex"
        )),
        card("art_translation", CapabilityID.translation, "Translation", TranslationPayload(
            sourceText: "Where is the train station?",
            sourceLanguage: "English",
            translatedText: "Onde fica a estação de comboios?",
            targetLanguage: "Portuguese",
            pronunciation: "ON-deh FEE-kah ah esh-tah-SOWN deh kom-BOY-oosh"
        )),
        card("art_sports", CapabilityID.sports, "Tonight's scores", SportsPayload(
            kind: .scoreboard,
            league: "Sample League",
            title: "Tonight's scores",
            games: [
                .init(id: "g_1", home: .init(name: "Harbor City Hawks", abbreviation: "HCH"), away: .init(name: "Lakeside Lions", abbreviation: "LKL"), homeScore: 102, awayScore: 98, status: .final, detail: "Final"),
                .init(id: "g_2", home: .init(name: "River Town Rockets", abbreviation: "RTR"), away: .init(name: "Mountain Bears", abbreviation: "MTB"), homeScore: 54, awayScore: 60, status: .live, detail: "3rd quarter")
            ]
        )),
        card("art_product", CapabilityID.productCard, "Noise-canceling headphones", ProductCardPayload(
            layout: .comparison,
            title: "Noise-canceling headphones",
            products: [
                .init(id: "p_1", name: "Quiet One", brand: "Example Audio", price: "$249", rating: 4.6, reviewCount: 1_820, url: url("https://example.com/products/quiet-one"), highlights: ["30-hour battery", "Folds flat"]),
                .init(id: "p_2", name: "Studio Air", brand: "Sample Sound", price: "$199", rating: 4.4, reviewCount: 960, url: url("https://example.com/products/studio-air"), highlights: ["Lightweight", "Multipoint pairing"])
            ]
        ))
    ]

    static var allCardsConversation: ChatConversation {
        var items: [ChatItem] = [
            user("msg_cards_user", "Show me everything you can do.", minutesAgo: 3),
            assistant("msg_cards_reply", "Here's a quick tour of the cards I can show in a chat.", minutesAgo: 2)
        ]
        items += cardArtifacts.map(ChatItem.artifact)
        return ChatConversation(id: uuid(3), title: "Everything you can do", items: items, createdAt: date(minutesAgo: 3), updatedAt: date(minutesAgo: 1))
    }

    // MARK: - Tool approval

    static let toolApprovalConversation = ChatConversation(
        id: uuid(4),
        title: "Reminders for this week",
        items: [
            user("msg_tool_user_1", "Share my current location with Jordan.", minutesAgo: 8),
            .toolCall(ToolCallItem(
                id: "fc_declined",
                callID: "call_declined",
                name: "share_location",
                argumentsJSON: #"{"recipient":"Jordan"}"#,
                status: .completed,
                approval: .declined,
                capabilityID: CapabilityID.location,
                approvalSummary: "Share your current location with Jordan"
            )),
            .toolResult(ToolResultItem(
                id: "tr_declined",
                callID: "call_declined",
                name: "share_location",
                output: #"{"error":"The user declined this action."}"#,
                isError: true,
                createdAt: date(minutesAgo: 7.5)
            )),
            assistant("msg_tool_reply_1", "No problem. I won't share your location.", minutesAgo: 7.4),
            user("msg_tool_user_2", "Delete my reminder to call the dentist.", minutesAgo: 1),
            assistant("msg_tool_reply_2", "I'll delete that reminder for you.", minutesAgo: 0.9),
            .toolCall(ToolCallItem(
                id: "fc_pending",
                callID: "call_pending",
                name: "delete_reminder",
                argumentsJSON: #"{"title":"Call the dentist"}"#,
                status: .inProgress,
                approval: .pending,
                capabilityID: CapabilityID.reminders,
                approvalSummary: "Delete a reminder"
            ))
        ],
        createdAt: date(minutesAgo: 8),
        updatedAt: date(minutesAgo: 0.9)
    )

    // MARK: - Artifacts and files

    static let widgetHTML = """
    <!doctype html>
    <html>
    <head>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
      body { font: 15px -apple-system, system-ui, sans-serif; margin: 0; padding: 16px; background: transparent; color: #F3F2EE; }
      label { display: block; margin: 12px 0 4px; color: #9E9C96; }
      input[type=range] { width: 100%; }
      .result { font-size: 28px; font-weight: 600; margin-top: 16px; }
      button { margin-top: 16px; padding: 10px 16px; border: 0; border-radius: 12px; background: #D97757; color: #FFFFFF; font: inherit; }
    </style>
    </head>
    <body>
      <label for="perDay">Tasks finished per day: <span id="perDayValue">3</span></label>
      <input id="perDay" type="range" min="1" max="10" value="3">
      <label for="days">Days in a row: <span id="daysValue">14</span></label>
      <input id="days" type="range" min="1" max="60" value="14">
      <div class="result" id="result"></div>
      <button id="ask">Ask for a plan to keep this streak going</button>
      <script>
        const perDay = document.getElementById('perDay');
        const days = document.getElementById('days');
        function update() {
          document.getElementById('perDayValue').textContent = perDay.value;
          document.getElementById('daysValue').textContent = days.value;
          document.getElementById('result').textContent = (perDay.value * days.value) + ' tasks finished';
          if (window.openChatUI) { window.openChatUI.resize(document.body.scrollHeight); }
        }
        perDay.addEventListener('input', update);
        days.addEventListener('input', update);
        document.getElementById('ask').addEventListener('click', function () {
          if (window.openChatUI) {
            window.openChatUI.sendFollowUp('Help me keep a ' + days.value + '-day streak of ' + perDay.value + ' tasks a day.');
          }
        });
        update();
      </script>
    </body>
    </html>
    """

    static let widgetArtifact = card("art_widget", CapabilityID.interactiveWidget, "Task streak calculator", InteractiveWidgetPayload(
        title: "Task streak calculator",
        html: widgetHTML,
        initialHeight: 280
    ))

    static let csvText = "date,tasks_finished\n2026-11-24,4\n2026-11-25,3\n2026-11-26,5\n2026-11-27,2\n2026-11-28,4\n"

    static var artifactsConversation: ChatConversation {
        let artifactPayload = ArtifactPayload(
            title: "Weekly habit tracker",
            contentType: .html,
            content: "<!doctype html><html><body><h1>Weekly habit tracker</h1><p>Check off each day you finish your tasks.</p></body></html>"
        )
        let filePayload = FilePayload(filename: "task-history.csv", mimeType: "text/csv", base64Data: Data(csvText.utf8).base64EncodedString())
        let artifact = ArtifactItem(
            id: "art_tracker",
            kind: .artifact,
            title: artifactPayload.title,
            mimeType: "text/html",
            storage: .inline(artifactPayload.content),
            capabilityID: CapabilityID.artifact,
            payload: payloadJSON(artifactPayload),
            createdAt: date(minutesAgo: 1)
        )
        let file = ArtifactItem(
            id: "art_csv",
            kind: .file,
            title: "Task history",
            mimeType: "text/csv",
            filename: filePayload.filename,
            storage: .data(Data(csvText.utf8)),
            capabilityID: CapabilityID.file,
            payload: payloadJSON(filePayload),
            createdAt: date(minutesAgo: 1)
        )
        let guidePayload = ArtifactPayload(
            title: "Streak habits guide",
            contentType: .markdown,
            content: """
            # Streak habits guide

            A streak works when the daily step is **small enough to finish on a bad day**.

            ## Pick the step
            - One task you can finish in under 10 minutes
            - Tied to something you already do, like coffee or a commute
            - Easy to check: done or not done

            ## When you miss a day
            1. Don't restart from zero in your head. Count the week, not the run.
            2. Do the smallest version of the task the next day.
            3. Look at *why* you missed it before changing the plan.

            > Consistency beats intensity.
            """
        )
        let guide = ArtifactItem(
            id: "art_guide",
            kind: .artifact,
            title: guidePayload.title,
            mimeType: "text/markdown",
            storage: .inline(guidePayload.content),
            capabilityID: CapabilityID.artifact,
            payload: payloadJSON(guidePayload),
            createdAt: date(minutesAgo: 1)
        )
        return ChatConversation(
            id: uuid(5),
            title: "Task streak tools",
            items: [
                user("msg_art_user", "Build me a streak calculator, a habit tracker page, and export my task history.", minutesAgo: 4),
                assistant("msg_art_reply", "Here's a calculator you can try right here, a habit tracker page, and your task history as a CSV file.", minutesAgo: 2),
                .artifact(widgetArtifact),
                .artifact(artifact),
                .artifact(guide),
                .artifact(file)
            ],
            createdAt: date(minutesAgo: 4),
            updatedAt: date(minutesAgo: 1)
        )
    }

    // MARK: - Workspace shell

    static let workspaceProjects: [ChatProject] = [
        ChatProject(id: uuid(101), name: "Kitchen remodel", instructions: "Keep budgets in US dollars.", isPinned: true, createdAt: date(minutesAgo: 60 * 24 * 20)),
        ChatProject(id: uuid(102), name: "Trip to Lisbon", instructions: "We travel in March with two kids.", isPinned: true, createdAt: date(minutesAgo: 60 * 24 * 10)),
        ChatProject(id: uuid(103), name: "Book club", createdAt: date(minutesAgo: 60 * 24 * 40))
    ]

    static var workspaceConversations: [ChatConversation] {
        func conversation(_ id: Int, _ title: String, question: String, answer: String, hoursAgo: Double, project: Int? = nil, pinned: Bool = false, unread: Bool = false) -> ChatConversation {
            let minutes = hoursAgo * 60
            return ChatConversation(
                id: uuid(id),
                title: title,
                items: [
                    user("msg_ws_\(id)_user", question, minutesAgo: minutes),
                    assistant("msg_ws_\(id)_reply", answer, minutesAgo: minutes - 1)
                ],
                createdAt: date(minutesAgo: minutes),
                updatedAt: date(minutesAgo: minutes - 1),
                projectID: project.map(uuid),
                isPinned: pinned,
                isUnread: unread
            )
        }
        return [
            conversation(201, "Weekly meal plan", question: "Plan five easy dinners for this week.", answer: "Here are five dinners that each take under 30 minutes.", hoursAgo: 30, pinned: true),
            conversation(202, "Cabinet colors", question: "What cabinet colors go with oak floors?", answer: "Soft white, sage green, and navy all pair well with oak.", hoursAgo: 4, project: 101),
            conversation(203, "Countertop budget", question: "Estimate the cost of quartz countertops for a small kitchen.", answer: "For about 30 square feet, expect roughly $1,500 to $3,000 installed.", hoursAgo: 50, project: 101),
            conversation(204, "Day trips from Lisbon", question: "What are good day trips from Lisbon with kids?", answer: "Sintra, Cascais, and the Oceanário are all easy and kid-friendly.", hoursAgo: 2, project: 102, unread: true),
            conversation(205, "Fix a squeaky door", question: "How do I fix a squeaky door hinge?", answer: "Lift the hinge pin, wipe it clean, and add a little petroleum jelly.", hoursAgo: 1),
            conversation(206, "Birthday message", question: "Write a short birthday message for my coworker.", answer: "Happy birthday! Thanks for making the team better every day.", hoursAgo: 26),
            conversation(207, "Discussion questions", question: "Suggest discussion questions for our next book.", answer: "Here are six questions to get the conversation going.", hoursAgo: 120, project: 103)
        ]
    }
}
