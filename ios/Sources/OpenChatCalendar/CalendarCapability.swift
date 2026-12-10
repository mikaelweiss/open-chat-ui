import Foundation
import OpenChatUI
#if canImport(EventKit)
import EventKit
#endif

/// A parsed Calendar tool call. Pure, so approval copy and validation can be tested without EventKit.
public enum CalendarRequest: Sendable, Hashable {
    case list(start: Date, end: Date)
    case create(title: String, start: Date, end: Date, isAllDay: Bool, location: String?, notes: String?, calendarName: String?)
    case delete(title: String, on: Date?)

    public enum ParseError: Error, Sendable, Hashable {
        case unknownTool
        case missingTitle
        case missingStart
        case endBeforeStart
        case rangeTooLong
    }

    public static let defaultEventLength: TimeInterval = 60 * 60
    public static let maximumListDays = 62

    public static func parse(toolName: String, argumentsJSON: String, now: Date = Date(), calendar: Calendar = .current) -> Result<CalendarRequest, ParseError> {
        let arguments = ToolArguments(argumentsJSON)
        switch toolName {
        case CalendarCapability.listTool:
            let start = arguments.date("start") ?? calendar.startOfDay(for: now)
            let end = arguments.date("end") ?? calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
            guard end > start else { return .failure(.endBeforeStart) }
            guard end.timeIntervalSince(start) <= Double(maximumListDays) * 86_400 else { return .failure(.rangeTooLong) }
            return .success(.list(start: start, end: end))
        case CalendarCapability.createTool:
            guard let title = arguments.string("title") else { return .failure(.missingTitle) }
            guard let start = arguments.date("start") else { return .failure(.missingStart) }
            let isAllDay = arguments.bool("isAllDay") ?? false
            let fallbackEnd = isAllDay ? (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? start) : start.addingTimeInterval(defaultEventLength)
            let end = arguments.date("end") ?? fallbackEnd
            guard end >= start else { return .failure(.endBeforeStart) }
            return .success(.create(
                title: title,
                start: isAllDay ? calendar.startOfDay(for: start) : start,
                end: end,
                isAllDay: isAllDay,
                location: arguments.string("location"),
                notes: arguments.string("notes"),
                calendarName: arguments.string("calendarName")
            ))
        case CalendarCapability.deleteTool:
            guard let title = arguments.string("title") else { return .failure(.missingTitle) }
            return .success(.delete(title: title, on: arguments.date("date")))
        default:
            return .failure(.unknownTool)
        }
    }

    /// Plain-language description for the approval card, phrased to follow "<Assistant> wants to".
    public func approvalSummary(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch self {
        case .list(let start, let end):
            // A span of one day or less reads as the day it starts, even when it begins mid-day
            // and runs into the next morning.
            let from = CapabilityText.day(start, locale: locale, timeZone: timeZone)
            if end.timeIntervalSince(start) <= 86_400 { return "Read your calendar for \(from)" }
            let to = CapabilityText.day(end.addingTimeInterval(-1), locale: locale, timeZone: timeZone)
            return from == to ? "Read your calendar for \(from)" : "Read your calendar from \(from) to \(to)"
        case .create(let title, let start, _, let isAllDay, _, _, _):
            let when = isAllDay ? CapabilityText.day(start, locale: locale, timeZone: timeZone) : CapabilityText.dayAndTime(start, locale: locale, timeZone: timeZone)
            return "Add \(CapabilityText.quoted(title)) to your calendar on \(when)"
        case .delete(let title, _):
            return "Delete the event \(CapabilityText.quoted(title)) from your calendar"
        }
    }

    public static func message(for error: ParseError) -> String {
        switch error {
        case .unknownTool: return "This Calendar action isn't available."
        case .missingTitle: return "The event needs a title."
        case .missingStart: return "The event needs a start date and time."
        case .endBeforeStart: return "The event ends before it starts."
        case .rangeTooLong: return "Ask for at most two months of events at a time."
        }
    }
}

/// Reads and changes calendar events with EventKit. Every tool asks first by default.
public struct CalendarCapability: ChatCapability {
    public static let listTool = "list_events"
    public static let createTool = "create_event"
    public static let deleteTool = "delete_event"
    static let maximumListed = 100

    public let id = CapabilityID.calendar
    public let displayName = "Calendar"
    public let systemImage = "calendar"
    public let defaultApprovalPolicy: ApprovalPolicy = .ask

    public init() {}

    public var tools: [ChatToolDefinition] {
        let isoHint = "ISO 8601 date and time, for example 2026-12-10T09:00:00-08:00."
        return [
            ChatToolDefinition(
                name: Self.listTool,
                description: "List calendar events in a date range. Defaults to the next 7 days.",
                parameters: .object(properties: [
                    "start": .string(description: isoHint),
                    "end": .string(description: isoHint)
                ])
            ).readOnly(),
            ChatToolDefinition(
                name: Self.createTool,
                description: "Add an event to the calendar.",
                parameters: .object(
                    properties: [
                        "title": .string(),
                        "start": .string(description: isoHint),
                        "end": .string(description: isoHint + " Defaults to one hour after start."),
                        "isAllDay": .boolean(),
                        "location": .string(),
                        "notes": .string(),
                        "calendarName": .string(description: "Leave out to use the default calendar.")
                    ],
                    required: ["title", "start"]
                )
            ),
            ChatToolDefinition(
                name: Self.deleteTool,
                description: "Delete an upcoming event by title.",
                parameters: .object(
                    properties: [
                        "title": .string(),
                        "date": .string(description: "The event's date, if known. " + isoHint)
                    ],
                    required: ["title"]
                )
            )
        ]
    }

    public func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        guard case .success(let request) = CalendarRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON) else { return nil }
        return request.approvalSummary()
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        var calendar = Calendar.current
        calendar.timeZone = context.timeZone
        let request: CalendarRequest
        switch CalendarRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON, now: context.now, calendar: calendar) {
        case .success(let parsed): request = parsed
        case .failure(let error): return .failure(CalendarRequest.message(for: error))
        }
        #if canImport(EventKit)
        return await CalendarStore.run(request, now: context.now)
        #else
        return .failure("Calendar isn't available on this device.")
        #endif
    }
}

#if canImport(EventKit)
/// EventKit work for one tool call. The event store is created per call and never shared.
enum CalendarStore {
    private static let log = OpenChatLog(category: "Connectors.Calendar")

    static func run(_ request: CalendarRequest, now: Date) async -> CapabilityResult {
        let store = EKEventStore()
        do {
            guard try await store.requestFullAccessToEvents() else {
                return .failure("Calendar access is off. You can turn it on in Settings > Privacy & Security > Calendars.")
            }
        } catch {
            log.error("Calendar access request failed: \(error)")
            return .failure("This app can't access Calendar on this device.")
        }

        do {
            switch request {
            case .list(let start, let end):
                let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
                let events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
                let items: [JSONValue] = events.prefix(CalendarCapability.maximumListed).map(describe)
                return .json(["count": .number(Double(events.count)), "events": .array(items)])

            case .create(let title, let start, let end, let isAllDay, let location, let notes, let calendarName):
                let event = EKEvent(eventStore: store)
                event.title = title
                event.startDate = start
                event.endDate = end
                event.isAllDay = isAllDay
                event.location = location
                event.notes = notes
                let writable = store.calendars(for: .event).filter(\.allowsContentModifications)
                if let calendarName {
                    guard let match = writable.first(where: { $0.title.compare(calendarName, options: [.caseInsensitive]) == .orderedSame }) else {
                        let names = writable.map(\.title).joined(separator: ", ")
                        return .failure("There's no calendar called \(CapabilityText.quoted(calendarName)). Calendars: \(names).")
                    }
                    event.calendar = match
                } else if let calendar = store.defaultCalendarForNewEvents {
                    event.calendar = calendar
                } else {
                    return .failure("There's no calendar to add this event to.")
                }
                try store.save(event, span: .thisEvent, commit: true)
                return .json(.object(["status": "created", "event": describe(event)]))

            case .delete(let title, let day):
                let windowStart = day.map { Calendar.current.startOfDay(for: $0) } ?? now
                let windowEnd = day.flatMap { Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: $0)) }
                    ?? now.addingTimeInterval(Double(CalendarRequest.maximumListDays) * 86_400)
                let predicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: nil)
                let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
                let matches = store.events(matching: predicate)
                    .filter { $0.calendar?.allowsContentModifications == true && ($0.title ?? "").compare(title, options: options) == .orderedSame }
                    .sorted { $0.startDate < $1.startDate }
                guard let event = matches.first else {
                    return .failure("No upcoming event called \(CapabilityText.quoted(title)) was found.")
                }
                let description = describe(event)
                try store.remove(event, span: .thisEvent, commit: true)
                return .json(.object(["status": "deleted", "event": description]))
            }
        } catch {
            log.error("Calendar action failed: \(error)")
            return .failure("Calendar couldn't be updated. Try again.")
        }
    }

    private static func describe(_ event: EKEvent) -> JSONValue {
        var item: [String: JSONValue] = [
            "title": .string(event.title ?? ""),
            "start": .string(event.startDate.formatted(.iso8601)),
            "end": .string(event.endDate.formatted(.iso8601)),
            "isAllDay": .bool(event.isAllDay),
            "calendar": .string(event.calendar?.title ?? "")
        ]
        if let location = event.location, !location.isEmpty { item["location"] = .string(location) }
        return .object(item)
    }
}
#endif

extension CapabilityViewRegistry {
    /// Calendar has no custom card; its calls show as tool steps and approval cards.
    @discardableResult
    public func registerCalendar() -> [any ChatCapability] {
        [CalendarCapability()]
    }
}
