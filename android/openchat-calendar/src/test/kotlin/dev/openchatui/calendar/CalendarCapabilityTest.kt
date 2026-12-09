package dev.openchatui.calendar

import dev.openchatui.core.CapabilityContext
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.PayloadCoding
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test

/** An in-memory calendar so the capability's logic runs without CalendarContract. */
private class FakeCalendar(var granted: Boolean = true) : CalendarDataProvider {
    val calendars = mutableListOf(CalendarInfo("1", "Personal", true, isPrimary = true), CalendarInfo("2", "Holidays", false))
    val stored = mutableListOf<CalendarEvent>()

    override suspend fun requestAccess(): Boolean = granted

    override suspend fun calendars(): List<CalendarInfo> = calendars

    override suspend fun events(start: Instant, end: Instant): List<CalendarEvent> = stored.filter { it.start < end && it.end > start }

    override suspend fun insert(event: CalendarEvent, timeZone: ZoneId): CalendarEvent = event.copy(id = "e${stored.size + 1}").also { stored.add(it) }

    override suspend fun delete(event: CalendarEvent) {
        stored.removeAll { it.id == event.id }
    }
}

@DisplayName("Calendar connector")
class CalendarCapabilityTest {
    private val now: Instant = PayloadCoding.parseDate("2026-12-08T12:00:00Z")!!
    private val context = CapabilityContext(conversationId = UUID.randomUUID(), timeZone = ZoneOffset.UTC, now = now)

    private fun parse(tool: String, json: String) = CalendarRequest.parse(tool, json, now, ZoneOffset.UTC)

    @Test
    @DisplayName("Asks before running by default")
    fun defaultsToAsk() {
        assertEquals(ApprovalPolicy.Ask, CalendarCapability().defaultApprovalPolicy)
        assertEquals(CapabilityId.CALENDAR, CalendarCapability().id)
    }

    @Test
    @DisplayName("Events default to one hour, and ranges are validated")
    fun parsing() {
        val created = parse("create_event", """{"title":"Lunch","start":"2026-12-10T12:00:00Z"}""") as CalendarRequest.ParseResult.Success
        val create = created.request as CalendarRequest.Create
        assertEquals(CalendarRequest.DEFAULT_EVENT_LENGTH, Duration.between(create.start, create.end))
        assertFalse(create.isAllDay)

        assertEquals(CalendarRequest.ParseResult.Failure(CalendarRequest.ParseError.MissingStart), parse("create_event", """{"title":"Lunch"}"""))
        assertEquals(
            CalendarRequest.ParseResult.Failure(CalendarRequest.ParseError.EndBeforeStart),
            parse("create_event", """{"title":"Lunch","start":"2026-12-10T12:00:00Z","end":"2026-12-10T11:00:00Z"}"""),
        )
        assertEquals(
            CalendarRequest.ParseResult.Failure(CalendarRequest.ParseError.RangeTooLong),
            parse("list_events", """{"start":"2026-01-01T00:00:00Z","end":"2026-12-31T00:00:00Z"}"""),
        )
        val list = (parse("list_events", "{}") as CalendarRequest.ParseResult.Success).request as CalendarRequest.ListEvents
        assertEquals(PayloadCoding.parseDate("2026-12-08T00:00:00Z"), list.start)
        assertEquals(Duration.ofDays(7), Duration.between(list.start, list.end))
    }

    @Test
    @DisplayName("All-day events start at midnight and last a day")
    fun allDay() {
        val request = (parse("create_event", """{"title":"Trip","start":"2026-12-10T15:00:00Z","isAllDay":true}""") as CalendarRequest.ParseResult.Success).request
        val create = request as CalendarRequest.Create
        assertEquals(PayloadCoding.parseDate("2026-12-10T00:00:00Z"), create.start)
        assertEquals(PayloadCoding.parseDate("2026-12-11T00:00:00Z"), create.end)
        assertEquals("Add \"Trip\" to your calendar on Thursday, Dec 10", create.approvalSummary(Locale.US, ZoneOffset.UTC))
    }

    @Test
    @DisplayName("Summaries name the event and when it happens")
    fun summaries() {
        val start = PayloadCoding.parseDate("2026-12-10T09:00:00Z")!!
        val midnight = PayloadCoding.parseDate("2026-12-10T00:00:00Z")!!
        val create = CalendarRequest.Create("Dentist", start, start.plusSeconds(3_600), false, null, null, null)
        assertEquals("Add \"Dentist\" to your calendar on Thursday, Dec 10 at 9:00 AM", create.approvalSummary(Locale.US, ZoneOffset.UTC))
        assertEquals("Read your calendar for Thursday, Dec 10", CalendarRequest.ListEvents(start, start.plusSeconds(86_400)).approvalSummary(Locale.US, ZoneOffset.UTC))
        assertEquals(
            "Read your calendar from Thursday, Dec 10 to Saturday, Dec 12",
            CalendarRequest.ListEvents(midnight, midnight.plusSeconds(3 * 86_400)).approvalSummary(Locale.US, ZoneOffset.UTC),
        )
        assertEquals("Delete the event \"Dentist\" from your calendar", CalendarRequest.Delete("Dentist", null).approvalSummary())
    }

    @Test
    @DisplayName("Create, list, and delete use writable calendars and match titles exactly")
    fun roundTrip() = runTest {
        val calendar = FakeCalendar()
        val capability = CalendarCapability(calendar)
        val created = capability.execute("create_event", """{"title":"Dentist","start":"2026-12-10T09:00:00Z"}""", context)
        assertFalse(created.isError, created.output)
        assertEquals("Personal", calendar.stored.single().calendarName)

        val readOnly = capability.execute("create_event", """{"title":"X","start":"2026-12-10T09:00:00Z","calendarName":"Holidays"}""", context)
        assertTrue(readOnly.isError)
        assertTrue(readOnly.output.contains("Personal"))

        assertTrue(capability.execute("list_events", "{}", context).output.contains("Dentist"))
        assertTrue(capability.execute("delete_event", """{"title":"Dent"}""", context).isError, "Partial titles don't delete")
        assertFalse(capability.execute("delete_event", """{"title":"dentist"}""", context).isError)
        assertTrue(calendar.stored.isEmpty())
    }

    @Test
    @DisplayName("Declined access and missing setup fail in plain language")
    fun accessFailures() = runTest {
        val declined = CalendarCapability(FakeCalendar(granted = false)).execute("list_events", "{}", context)
        assertTrue(declined.isError)
        assertTrue(declined.output.contains("access is off"))
        assertTrue(CalendarCapability().execute("list_events", "{}", context).output.contains("set up"))
    }
}
