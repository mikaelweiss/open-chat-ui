import Foundation
import Testing
import OpenChatCore
import OpenChatModels
import OpenChatUI
@testable import OpenChatCalendar
@testable import OpenChatHealth
@testable import OpenChatLocation
@testable import OpenChatReminders

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let usEnglish = Locale(identifier: "en_US")

@Suite("Apple connector requests")
struct ConnectorRequestTests {
    @Test("Every Apple connector asks before running by default")
    func defaultsToAsk() {
        let capabilities: [any ChatCapability] = [RemindersCapability(), CalendarCapability(), LocationCapability(), HealthCapability()]
        for capability in capabilities {
            #expect(capability.defaultApprovalPolicy == .ask, "\(capability.id) should ask first")
            #expect(!capability.tools.isEmpty)
        }
        #expect(RemindersCapability().id == CapabilityID.reminders)
        #expect(CalendarCapability().id == CapabilityID.calendar)
        #expect(LocationCapability().id == CapabilityID.location)
        #expect(HealthCapability().id == CapabilityID.health)
    }

    @Test("The tool-approval fixture's reminder call matches the Reminders tool and summary")
    func fixtureMatchesCapability() throws {
        let call = try #require(MockScenario.toolApproval.seedConversations.first?.items.compactMap(\.toolCall).first { $0.approval == .pending })
        let capability = RemindersCapability()
        #expect(capability.tools.contains { $0.name == call.name })
        #expect(capability.approvalSummary(toolName: call.name, argumentsJSON: call.argumentsJSON) == call.approvalSummary)
    }

    @Test("Reminder summaries read as an action after \"<Assistant> wants to\"")
    func reminderSummaries() throws {
        let due = try #require(PayloadCoding.parseDate("2026-12-10T09:00:00Z"))
        let create = ReminderRequest.create(title: "Call the dentist", notes: nil, due: due, listName: nil, priority: nil)
        #expect(create.approvalSummary(locale: usEnglish, timeZone: utc) == "Add a reminder \"Call the dentist\" for Thursday, Dec 10 at 9:00 AM")
        #expect(ReminderRequest.delete(title: "x").approvalSummary() == "Delete a reminder")
        #expect(ReminderRequest.complete(title: "Water plants").approvalSummary() == "Mark the reminder \"Water plants\" as done")
        #expect(ReminderRequest.list(listName: nil).approvalSummary() == "Read your reminders")
    }

    @Test("Reminder parsing requires a title and clamps priority")
    func reminderParsing() {
        #expect(ReminderRequest.parse(toolName: "create_reminder", argumentsJSON: #"{"title":"  "}"#) == .failure(.missingTitle))
        #expect(ReminderRequest.parse(toolName: "rename_reminder", argumentsJSON: "{}") == .failure(.unknownTool))
        #expect(ReminderRequest.parse(toolName: "delete_reminder", argumentsJSON: "not json") == .failure(.missingTitle))
        guard case .success(.create(_, _, _, _, let priority)) = ReminderRequest.parse(toolName: "create_reminder", argumentsJSON: #"{"title":"A","priority":42}"#) else {
            Issue.record("Expected a create request")
            return
        }
        #expect(priority == 9)
    }

    @Test("Title matching prefers exact matches and refuses ambiguous partial ones")
    func titleMatching() {
        let titles = ["Call the dentist", "Call mom", "Water plants"]
        #expect(ReminderRequest.bestMatch(for: "call MOM", in: titles, title: { $0 }) == "Call mom")
        #expect(ReminderRequest.bestMatch(for: "plants", in: titles, title: { $0 }) == "Water plants")
        #expect(ReminderRequest.bestMatch(for: "call", in: titles, title: { $0 }) == nil)
        #expect(ReminderRequest.bestMatch(for: "groceries", in: titles, title: { $0 }) == nil)
    }

    @Test("Calendar events default to one hour, and ranges are validated")
    func calendarParsing() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let now = try #require(PayloadCoding.parseDate("2026-12-08T12:00:00Z"))

        let created = CalendarRequest.parse(toolName: "create_event", argumentsJSON: #"{"title":"Lunch","start":"2026-12-10T12:00:00Z"}"#, now: now, calendar: calendar)
        guard case .success(.create(_, let start, let end, false, _, _, _)) = created else {
            Issue.record("Expected a timed create request")
            return
        }
        #expect(end.timeIntervalSince(start) == CalendarRequest.defaultEventLength)

        #expect(CalendarRequest.parse(toolName: "create_event", argumentsJSON: #"{"title":"Lunch"}"#, now: now, calendar: calendar) == .failure(.missingStart))
        #expect(CalendarRequest.parse(toolName: "create_event", argumentsJSON: #"{"title":"Lunch","start":"2026-12-10T12:00:00Z","end":"2026-12-10T11:00:00Z"}"#, now: now, calendar: calendar) == .failure(.endBeforeStart))
        #expect(CalendarRequest.parse(toolName: "list_events", argumentsJSON: #"{"start":"2026-01-01T00:00:00Z","end":"2026-12-31T00:00:00Z"}"#, now: now, calendar: calendar) == .failure(.rangeTooLong))

        guard case .success(.list(let listStart, let listEnd)) = CalendarRequest.parse(toolName: "list_events", argumentsJSON: "{}", now: now, calendar: calendar) else {
            Issue.record("Expected a default list request")
            return
        }
        #expect(listStart == calendar.startOfDay(for: now))
        #expect(listEnd.timeIntervalSince(listStart) == 7 * 86_400)
    }

    @Test("Calendar summaries name the event and when it happens")
    func calendarSummaries() throws {
        let start = try #require(PayloadCoding.parseDate("2026-12-10T09:00:00Z"))
        let create = CalendarRequest.create(title: "Dentist", start: start, end: start.addingTimeInterval(3_600), isAllDay: false, location: nil, notes: nil, calendarName: nil)
        #expect(create.approvalSummary(locale: usEnglish, timeZone: utc) == "Add \"Dentist\" to your calendar on Thursday, Dec 10 at 9:00 AM")
        let oneDay = CalendarRequest.list(start: start, end: start.addingTimeInterval(86_400))
        #expect(oneDay.approvalSummary(locale: usEnglish, timeZone: utc) == "Read your calendar for Thursday, Dec 10")
    }

    @Test("Location rounds approximate readings and describes sharing honestly")
    func location() {
        let reading = LocationReading(latitude: 47.60621, longitude: -122.33207, accuracyMeters: 12)
        let approximate = reading.rounded(precise: false)
        #expect(approximate.latitude == 47.61)
        #expect(approximate.longitude == -122.33)
        #expect(approximate.accuracyMeters == 1_000)
        #expect(reading.rounded(precise: true) == reading)
        #expect(LocationRequest.parse(toolName: "share_location", argumentsJSON: #"{"recipient":"Jordan"}"#)?.approvalSummary == "Share your current location with Jordan")
        #expect(LocationRequest.parse(toolName: "get_current_location", argumentsJSON: "{}") == .current(precise: false))
    }

    @Test("Health requests clamp the period and reject unknown metrics")
    func health() {
        let request = HealthRequest.parse(toolName: "read_health_data", argumentsJSON: #"{"metric":"steps","days":400}"#)
        #expect(request?.days == HealthRequest.maximumDays)
        #expect(request?.approvalSummary == "Read your step count for the last 30 days")
        #expect(HealthRequest.parse(toolName: "read_health_data", argumentsJSON: #"{"metric":"blood_type"}"#) == nil)
        #expect(HealthRequest.parse(toolName: "read_health_data", argumentsJSON: #"{"metric":"heartRate","days":1}"#)?.approvalSummary == "Read your heart rate for today")
    }
}
