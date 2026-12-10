package dev.openchatui.calendar

import dev.openchatui.core.CapabilityContext
import dev.openchatui.core.CapabilityResult
import dev.openchatui.core.CapabilityText
import dev.openchatui.core.ChatCapability
import dev.openchatui.core.ToolArguments
import dev.openchatui.core.failure
import dev.openchatui.core.json
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.ChatToolDefinition
import dev.openchatui.models.JsonSchemaValue
import dev.openchatui.models.JsonValue
import dev.openchatui.models.OpenChatLog
import dev.openchatui.ui.foundation.CapabilityViewRegistry
import java.text.Normalizer
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** A parsed Calendar tool call. Pure, so approval copy and validation can be tested without a calendar. */
public sealed interface CalendarRequest {
    public data class ListEvents(val start: Instant, val end: Instant) : CalendarRequest

    public data class Create(
        val title: String,
        val start: Instant,
        val end: Instant,
        val isAllDay: Boolean,
        val location: String?,
        val notes: String?,
        val calendarName: String?,
    ) : CalendarRequest

    public data class Delete(val title: String, val on: Instant?) : CalendarRequest

    public enum class ParseError(public val message: String) {
        UnknownTool("This Calendar action isn't available."),
        MissingTitle("The event needs a title."),
        MissingStart("The event needs a start date and time."),
        EndBeforeStart("The event ends before it starts."),
        RangeTooLong("Ask for at most two months of events at a time."),
    }

    public sealed interface ParseResult {
        public data class Success(val request: CalendarRequest) : ParseResult

        public data class Failure(val error: ParseError) : ParseResult
    }

    /** Plain-language description for the approval card, phrased to follow "<Assistant> wants to". */
    public fun approvalSummary(locale: Locale = Locale.getDefault(), timeZone: ZoneId = ZoneId.systemDefault()): String = when (this) {
        is ListEvents -> {
            // A span of one day or less reads as the day it starts, even when it begins mid-day
            // and runs into the next morning.
            val from = CapabilityText.day(start, locale, timeZone)
            if (Duration.between(start, end) <= Duration.ofDays(1)) {
                "Read your calendar for $from"
            } else {
                val to = CapabilityText.day(end.minusSeconds(1), locale, timeZone)
                if (from == to) "Read your calendar for $from" else "Read your calendar from $from to $to"
            }
        }
        is Create -> {
            val whenText = if (isAllDay) CapabilityText.day(start, locale, timeZone) else CapabilityText.dayAndTime(start, locale, timeZone)
            "Add ${CapabilityText.quoted(title)} to your calendar on $whenText"
        }
        is Delete -> "Delete the event ${CapabilityText.quoted(title)} from your calendar"
    }

    public companion object {
        public val DEFAULT_EVENT_LENGTH: Duration = Duration.ofHours(1)
        public const val MAXIMUM_LIST_DAYS: Long = 62

        internal fun startOfDay(instant: Instant, zone: ZoneId): Instant = instant.atZone(zone).truncatedTo(ChronoUnit.DAYS).toInstant()

        public fun parse(toolName: String, argumentsJson: String, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): ParseResult {
            val arguments = ToolArguments(argumentsJson)
            fun fail(error: ParseError) = ParseResult.Failure(error)
            return when (toolName) {
                CalendarCapability.LIST_TOOL -> {
                    val start = arguments.date("start") ?: startOfDay(now, zone)
                    val end = arguments.date("end") ?: start.atZone(zone).plusDays(7).toInstant()
                    when {
                        !end.isAfter(start) -> fail(ParseError.EndBeforeStart)
                        Duration.between(start, end) > Duration.ofDays(MAXIMUM_LIST_DAYS) -> fail(ParseError.RangeTooLong)
                        else -> ParseResult.Success(ListEvents(start, end))
                    }
                }
                CalendarCapability.CREATE_TOOL -> {
                    val title = arguments.string("title") ?: return fail(ParseError.MissingTitle)
                    val start = arguments.date("start") ?: return fail(ParseError.MissingStart)
                    val isAllDay = arguments.bool("isAllDay") ?: false
                    val fallbackEnd = if (isAllDay) startOfDay(start, zone).atZone(zone).plusDays(1).toInstant() else start.plus(DEFAULT_EVENT_LENGTH)
                    val end = arguments.date("end") ?: fallbackEnd
                    if (end.isBefore(start)) return fail(ParseError.EndBeforeStart)
                    ParseResult.Success(
                        Create(
                            title = title,
                            start = if (isAllDay) startOfDay(start, zone) else start,
                            end = end,
                            isAllDay = isAllDay,
                            location = arguments.string("location"),
                            notes = arguments.string("notes"),
                            calendarName = arguments.string("calendarName"),
                        ),
                    )
                }
                CalendarCapability.DELETE_TOOL -> {
                    val title = arguments.string("title") ?: return fail(ParseError.MissingTitle)
                    ParseResult.Success(Delete(title, arguments.date("date")))
                }
                else -> fail(ParseError.UnknownTool)
            }
        }

        private val marks = Regex("\\p{Mn}+")

        internal fun fold(text: String): String = marks.replace(Normalizer.normalize(text.trim(), Normalizer.Form.NFD), "").lowercase(Locale.ROOT)
    }
}

/** A calendar the connector can read or write. */
public data class CalendarInfo(val id: String, val name: String, val isWritable: Boolean, val isPrimary: Boolean = false)

/** An event as the connector sees it. */
public data class CalendarEvent(
    val id: String,
    val title: String,
    val start: Instant,
    val end: Instant,
    val isAllDay: Boolean = false,
    val location: String? = null,
    val notes: String? = null,
    val calendarId: String,
    val calendarName: String,
)

/** Where events live. [CalendarContractStore] reads the device calendar; tests use an in-memory fake. */
public interface CalendarDataProvider {
    /** Asks for calendar access if needed. Return `false` when the person declines. */
    public suspend fun requestAccess(): Boolean

    public suspend fun calendars(): List<CalendarInfo>

    public suspend fun events(start: Instant, end: Instant): List<CalendarEvent>

    /** Saves a new event and returns it with its stored ID. */
    public suspend fun insert(event: CalendarEvent, timeZone: ZoneId): CalendarEvent

    public suspend fun delete(event: CalendarEvent)
}

/** Reads and changes device calendar events. Every tool asks first by default. */
public class CalendarCapability(private val provider: CalendarDataProvider? = null) : ChatCapability {
    override val id: String = CapabilityId.CALENDAR
    override val displayName: String = "Calendar"
    override val systemImage: String = "calendar"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.Ask

    override val tools: List<ChatToolDefinition>
        get() {
            val isoHint = "ISO 8601 date and time, for example 2026-12-10T09:00:00-08:00."
            return listOf(
                ChatToolDefinition(
                    LIST_TOOL,
                    "List calendar events in a date range. Defaults to the next 7 days.",
                    JsonSchemaValue.Object(linkedMapOf("start" to JsonSchemaValue.String(isoHint), "end" to JsonSchemaValue.String(isoHint))),
                ).readOnly(),
                ChatToolDefinition(
                    CREATE_TOOL,
                    "Add an event to the calendar.",
                    JsonSchemaValue.Object(
                        linkedMapOf(
                            "title" to JsonSchemaValue.String(),
                            "start" to JsonSchemaValue.String(isoHint),
                            "end" to JsonSchemaValue.String("$isoHint Defaults to one hour after start."),
                            "isAllDay" to JsonSchemaValue.Boolean(),
                            "location" to JsonSchemaValue.String(),
                            "notes" to JsonSchemaValue.String(),
                            "calendarName" to JsonSchemaValue.String("Leave out to use the default calendar."),
                        ),
                        required = listOf("title", "start"),
                    ),
                ),
                ChatToolDefinition(
                    DELETE_TOOL,
                    "Delete an upcoming event by title.",
                    JsonSchemaValue.Object(
                        linkedMapOf("title" to JsonSchemaValue.String(), "date" to JsonSchemaValue.String("The event's date, if known. $isoHint")),
                        required = listOf("title"),
                    ),
                ),
            )
        }

    override fun approvalSummary(toolName: String, argumentsJson: String): String? =
        (CalendarRequest.parse(toolName, argumentsJson) as? CalendarRequest.ParseResult.Success)?.request?.approvalSummary()

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val request = when (val parsed = CalendarRequest.parse(toolName, argumentsJson, context.now, context.timeZone)) {
            is CalendarRequest.ParseResult.Success -> parsed.request
            is CalendarRequest.ParseResult.Failure -> return CapabilityResult.failure(parsed.error.message)
        }
        val store = provider ?: return CapabilityResult.failure("Calendar isn't set up in this app.")
        return try {
            if (!store.requestAccess()) {
                return CapabilityResult.failure("Calendar access is off. You can turn it on in Settings > Apps > Permissions.")
            }
            run(request, store, context)
        } catch (error: CancellationException) {
            throw error
        } catch (error: SecurityException) {
            log.error("Calendar access was refused: $error")
            CapabilityResult.failure("Calendar access is off. You can turn it on in Settings > Apps > Permissions.")
        } catch (error: Exception) {
            log.error("Calendar action failed: $error")
            CapabilityResult.failure("Calendar couldn't be updated. Try again.")
        }
    }

    private suspend fun run(request: CalendarRequest, store: CalendarDataProvider, context: CapabilityContext): CapabilityResult = when (request) {
        is CalendarRequest.ListEvents -> {
            val events = store.events(request.start, request.end).sortedBy { it.start }
            CapabilityResult.json(JsonObject(mapOf("count" to JsonPrimitive(events.size), "events" to JsonArray(events.take(MAXIMUM_LISTED).map(::describe)))))
        }
        is CalendarRequest.Create -> {
            val writable = store.calendars().filter { it.isWritable }
            val calendar = if (request.calendarName != null) {
                writable.firstOrNull { CalendarRequest.fold(it.name) == CalendarRequest.fold(request.calendarName) }
                    ?: return CapabilityResult.failure(
                        "There's no calendar called ${CapabilityText.quoted(request.calendarName)}. Calendars: ${writable.joinToString(", ") { it.name }}.",
                    )
            } else {
                writable.firstOrNull { it.isPrimary } ?: writable.firstOrNull()
                    ?: return CapabilityResult.failure("There's no calendar to add this event to.")
            }
            val saved = store.insert(
                CalendarEvent(
                    id = "",
                    title = request.title,
                    start = request.start,
                    end = request.end,
                    isAllDay = request.isAllDay,
                    location = request.location,
                    notes = request.notes,
                    calendarId = calendar.id,
                    calendarName = calendar.name,
                ),
                context.timeZone,
            )
            CapabilityResult.json(JsonObject(mapOf("status" to JsonPrimitive("created"), "event" to describe(saved))))
        }
        is CalendarRequest.Delete -> {
            val day = request.on
            val windowStart = day?.let { CalendarRequest.startOfDay(it, context.timeZone) } ?: context.now
            val windowEnd = day?.let { CalendarRequest.startOfDay(it, context.timeZone).atZone(context.timeZone).plusDays(1).toInstant() }
                ?: context.now.plus(Duration.ofDays(CalendarRequest.MAXIMUM_LIST_DAYS))
            val writableIds = store.calendars().filter { it.isWritable }.map { it.id }.toSet()
            val match = store.events(windowStart, windowEnd)
                .filter { it.calendarId in writableIds && CalendarRequest.fold(it.title) == CalendarRequest.fold(request.title) }
                .minByOrNull { it.start }
                ?: return CapabilityResult.failure("No upcoming event called ${CapabilityText.quoted(request.title)} was found.")
            store.delete(match)
            CapabilityResult.json(JsonObject(mapOf("status" to JsonPrimitive("deleted"), "event" to describe(match))))
        }
    }

    private fun describe(event: CalendarEvent): JsonValue {
        val item = linkedMapOf<String, JsonValue>(
            "title" to JsonPrimitive(event.title),
            "start" to JsonPrimitive(event.start.toString()),
            "end" to JsonPrimitive(event.end.toString()),
            "isAllDay" to JsonPrimitive(event.isAllDay),
            "calendar" to JsonPrimitive(event.calendarName),
        )
        event.location?.takeIf { it.isNotEmpty() }?.let { item["location"] = JsonPrimitive(it) }
        return JsonObject(item)
    }

    public companion object {
        public const val LIST_TOOL: String = "list_events"
        public const val CREATE_TOOL: String = "create_event"
        public const val DELETE_TOOL: String = "delete_event"
        internal const val MAXIMUM_LISTED = 100
        private val log = OpenChatLog("Connectors.Calendar")
    }
}

/** Calendar has no custom card; its calls show as tool steps and approval cards. */
public fun CapabilityViewRegistry.registerCalendar(provider: CalendarDataProvider?): List<ChatCapability> = listOf(CalendarCapability(provider))
