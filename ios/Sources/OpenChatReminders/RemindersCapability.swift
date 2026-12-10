import Foundation
import OpenChatUI
#if canImport(EventKit)
import EventKit
#endif

/// A parsed Reminders tool call. Pure, so approval copy and validation can be tested without EventKit.
public enum ReminderRequest: Sendable, Hashable {
    case list(listName: String?)
    case create(title: String, notes: String?, due: Date?, listName: String?, priority: Int?)
    case complete(title: String)
    case delete(title: String)

    public enum ParseError: Error, Sendable, Hashable {
        case unknownTool
        case missingTitle
    }

    public static func parse(toolName: String, argumentsJSON: String) -> Result<ReminderRequest, ParseError> {
        let arguments = ToolArguments(argumentsJSON)
        switch toolName {
        case RemindersCapability.listTool:
            return .success(.list(listName: arguments.string("listName")))
        case RemindersCapability.createTool:
            guard let title = arguments.string("title") else { return .failure(.missingTitle) }
            let priority = arguments.int("priority").map { min(max($0, 0), 9) }
            return .success(.create(title: title, notes: arguments.string("notes"), due: arguments.date("due"), listName: arguments.string("listName"), priority: priority))
        case RemindersCapability.completeTool:
            guard let title = arguments.string("title") else { return .failure(.missingTitle) }
            return .success(.complete(title: title))
        case RemindersCapability.deleteTool:
            guard let title = arguments.string("title") else { return .failure(.missingTitle) }
            return .success(.delete(title: title))
        default:
            return .failure(.unknownTool)
        }
    }

    /// Plain-language description for the approval card, phrased to follow "<Assistant> wants to".
    public func approvalSummary(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch self {
        case .list(let listName):
            if let listName { return "Read your \(CapabilityText.quoted(listName)) reminders" }
            return "Read your reminders"
        case .create(let title, _, let due, _, _):
            if let due {
                return "Add a reminder \(CapabilityText.quoted(title)) for \(CapabilityText.dayAndTime(due, locale: locale, timeZone: timeZone))"
            }
            return "Add a reminder \(CapabilityText.quoted(title))"
        case .complete(let title):
            return "Mark the reminder \(CapabilityText.quoted(title)) as done"
        case .delete:
            return "Delete a reminder"
        }
    }

    /// Picks the reminder a title refers to: an exact match first, then the only partial match.
    public static func bestMatch<Item>(for title: String, in items: [Item], title itemTitle: (Item) -> String) -> Item? {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if let exact = items.first(where: { itemTitle($0).compare(needle, options: options) == .orderedSame }) {
            return exact
        }
        let partial = items.filter { itemTitle($0).range(of: needle, options: options) != nil }
        return partial.count == 1 ? partial.first : nil
    }
}

/// Reads and changes reminders with EventKit. Every tool asks first by default.
public struct RemindersCapability: ChatCapability {
    public static let listTool = "list_reminders"
    public static let createTool = "create_reminder"
    public static let completeTool = "complete_reminder"
    public static let deleteTool = "delete_reminder"
    static let maximumListed = 50

    public let id = CapabilityID.reminders
    public let displayName = "Reminders"
    public let systemImage = "checklist"
    public let defaultApprovalPolicy: ApprovalPolicy = .ask

    public init() {}

    public var tools: [ChatToolDefinition] {
        let title = JSONSchemaValue.string(description: "The reminder's title, as the person said it.")
        return [
            ChatToolDefinition(
                name: Self.listTool,
                description: "List incomplete reminders, optionally from one list.",
                parameters: .object(properties: ["listName": .string(description: "Reminders list name.")])
            ).readOnly(),
            ChatToolDefinition(
                name: Self.createTool,
                description: "Add a reminder.",
                parameters: .object(
                    properties: [
                        "title": title,
                        "notes": .string(),
                        "due": .string(description: "Due date and time in ISO 8601, for example 2026-12-10T09:00:00-08:00."),
                        "listName": .string(description: "Reminders list name. Leave out to use the default list."),
                        "priority": .integer(description: "1 is high, 5 is medium, 9 is low. 0 means none.")
                    ],
                    required: ["title"]
                )
            ),
            ChatToolDefinition(
                name: Self.completeTool,
                description: "Mark an incomplete reminder as done.",
                parameters: .object(properties: ["title": title], required: ["title"])
            ),
            ChatToolDefinition(
                name: Self.deleteTool,
                description: "Delete an incomplete reminder.",
                parameters: .object(properties: ["title": title], required: ["title"])
            )
        ]
    }

    public func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        guard case .success(let request) = ReminderRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON) else { return nil }
        return request.approvalSummary()
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        let request: ReminderRequest
        switch ReminderRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON) {
        case .success(let parsed): request = parsed
        case .failure(.missingTitle): return .failure("The reminder needs a title.")
        case .failure(.unknownTool): return .failure("This Reminders action isn't available.")
        }
        #if canImport(EventKit)
        return await RemindersStore.run(request, context: context)
        #else
        return .failure("Reminders aren't available on this device.")
        #endif
    }
}

#if canImport(EventKit)
/// EventKit work for one tool call. The event store is created per call and never shared.
enum RemindersStore {
    private static let log = OpenChatLog(category: "Connectors.Reminders")

    struct Snapshot: Sendable {
        var identifier: String
        var title: String
        var listName: String
        var due: Date?
        var priority: Int
        var notes: String?
    }

    static func run(_ request: ReminderRequest, context: CapabilityContext) async -> CapabilityResult {
        let store = EKEventStore()
        do {
            guard try await store.requestFullAccessToReminders() else {
                return .failure("Reminders access is off. You can turn it on in Settings > Privacy & Security > Reminders.")
            }
        } catch {
            log.error("Reminders access request failed: \(error)")
            return .failure("This app can't access Reminders on this device.")
        }

        do {
            switch request {
            case .list(let listName):
                let calendars = try calendars(named: listName, in: store)
                let reminders = await incompleteReminders(in: store, calendars: calendars)
                let sorted = reminders.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                let items: [JSONValue] = sorted.prefix(RemindersCapability.maximumListed).map { reminder in
                    var item: [String: JSONValue] = ["title": .string(reminder.title), "list": .string(reminder.listName)]
                    if let due = reminder.due { item["due"] = .string(due.formatted(.iso8601)) }
                    if reminder.priority > 0 { item["priority"] = .number(Double(reminder.priority)) }
                    if let notes = reminder.notes, !notes.isEmpty { item["notes"] = .string(notes) }
                    return .object(item)
                }
                return .json(["count": .number(Double(reminders.count)), "reminders": .array(items)])

            case .create(let title, let notes, let due, let listName, let priority):
                let reminder = EKReminder(eventStore: store)
                reminder.title = title
                reminder.notes = notes
                guard let calendar = try calendars(named: listName, in: store)?.first ?? store.defaultCalendarForNewReminders() else {
                    return .failure("There's no Reminders list to add this to.")
                }
                reminder.calendar = calendar
                if let due {
                    var calendarSystem = Calendar.current
                    calendarSystem.timeZone = context.timeZone
                    reminder.dueDateComponents = calendarSystem.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                    reminder.addAlarm(EKAlarm(absoluteDate: due))
                }
                if let priority { reminder.priority = priority }
                try store.save(reminder, commit: true)
                var output: [String: JSONValue] = ["status": "created", "title": .string(title), "list": .string(calendar.title)]
                if let due { output["due"] = .string(due.formatted(.iso8601)) }
                return .json(.object(output))

            case .complete(let title), .delete(let title):
                let candidates = await incompleteReminders(in: store, calendars: nil)
                guard let match = ReminderRequest.bestMatch(for: title, in: candidates, title: \.title),
                      let reminder = store.calendarItem(withIdentifier: match.identifier) as? EKReminder else {
                    return .failure("No incomplete reminder called \(CapabilityText.quoted(title)) was found.")
                }
                if case .complete = request {
                    reminder.isCompleted = true
                    try store.save(reminder, commit: true)
                    return .json(["status": "completed", "title": .string(match.title)])
                }
                try store.remove(reminder, commit: true)
                return .json(["status": "deleted", "title": .string(match.title)])
            }
        } catch let error as ListLookupError {
            return .failure(error.message)
        } catch {
            log.error("Reminders action failed: \(error)")
            return .failure("Reminders couldn't be updated. Try again.")
        }
    }

    struct ListLookupError: Error {
        let message: String
    }

    /// `nil` means every list. Throws a plain message when the named list doesn't exist.
    private static func calendars(named name: String?, in store: EKEventStore) throws -> [EKCalendar]? {
        guard let name else { return nil }
        let all = store.calendars(for: .reminder)
        guard let match = ReminderRequest.bestMatch(for: name, in: all, title: \.title) else {
            let names = all.map(\.title).joined(separator: ", ")
            throw ListLookupError(message: "There's no Reminders list called \(CapabilityText.quoted(name)). Lists: \(names).")
        }
        return [match]
    }

    private static func incompleteReminders(in store: EKEventStore, calendars: [EKCalendar]?) async -> [Snapshot] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let snapshots = (reminders ?? []).map { reminder in
                    Snapshot(
                        identifier: reminder.calendarItemIdentifier,
                        title: reminder.title ?? "",
                        listName: reminder.calendar?.title ?? "",
                        due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                        priority: reminder.priority,
                        notes: reminder.notes
                    )
                }
                continuation.resume(returning: snapshots)
            }
        }
    }
}
#endif

extension CapabilityViewRegistry {
    /// Reminders has no custom card; its calls show as tool steps and approval cards.
    @discardableResult
    public func registerReminders() -> [any ChatCapability] {
        [RemindersCapability()]
    }
}
