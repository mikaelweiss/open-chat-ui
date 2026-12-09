package dev.openchatui.calendar

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.provider.CalendarContract
import dev.openchatui.ui.foundation.RuntimePermissionRequester
import dev.openchatui.ui.foundation.RuntimePermissions
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The device calendar through `CalendarContract`. Asks for `READ_CALENDAR` and `WRITE_CALENDAR`
 * through [permissions] the first time a tool runs.
 */
public class CalendarContractStore(
    context: Context,
    private val permissions: RuntimePermissionRequester? = null,
) : CalendarDataProvider {
    private val context = context.applicationContext
    private val resolver get() = context.contentResolver

    override suspend fun requestAccess(): Boolean =
        RuntimePermissions.ensure(context, listOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR), permissions)

    override suspend fun calendars(): List<CalendarInfo> = withContext(Dispatchers.IO) {
        val projection = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL,
            CalendarContract.Calendars.IS_PRIMARY,
            CalendarContract.Calendars.VISIBLE,
        )
        val result = mutableListOf<CalendarInfo>()
        resolver.query(CalendarContract.Calendars.CONTENT_URI, projection, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                if (cursor.getInt(4) == 0) continue
                val access = cursor.getInt(2)
                result.add(
                    CalendarInfo(
                        id = cursor.getLong(0).toString(),
                        name = cursor.getString(1) ?: "Calendar",
                        isWritable = access >= CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR,
                        isPrimary = cursor.getInt(3) == 1,
                    ),
                )
            }
        }
        result
    }

    override suspend fun events(start: Instant, end: Instant): List<CalendarEvent> = withContext(Dispatchers.IO) {
        val names = calendars().associate { it.id to it.name }
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, start.toEpochMilli())
            ContentUris.appendId(it, end.toEpochMilli())
        }.build()
        val projection = arrayOf(
            CalendarContract.Instances.EVENT_ID,
            CalendarContract.Instances.TITLE,
            CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END,
            CalendarContract.Instances.ALL_DAY,
            CalendarContract.Instances.EVENT_LOCATION,
            CalendarContract.Instances.DESCRIPTION,
            CalendarContract.Instances.CALENDAR_ID,
        )
        val result = mutableListOf<CalendarEvent>()
        resolver.query(uri, projection, null, null, "${CalendarContract.Instances.BEGIN} ASC")?.use { cursor ->
            while (cursor.moveToNext()) {
                val calendarId = cursor.getLong(7).toString()
                result.add(
                    CalendarEvent(
                        id = cursor.getLong(0).toString(),
                        title = cursor.getString(1) ?: "",
                        start = Instant.ofEpochMilli(cursor.getLong(2)),
                        end = Instant.ofEpochMilli(cursor.getLong(3)),
                        isAllDay = cursor.getInt(4) == 1,
                        location = cursor.getString(5),
                        notes = cursor.getString(6),
                        calendarId = calendarId,
                        calendarName = names[calendarId] ?: "",
                    ),
                )
            }
        }
        result
    }

    override suspend fun insert(event: CalendarEvent, timeZone: ZoneId): CalendarEvent = withContext(Dispatchers.IO) {
        // All-day events are stored at UTC midnight, as CalendarContract requires.
        val zone = if (event.isAllDay) ZoneOffset.UTC else timeZone
        val start = if (event.isAllDay) event.start.atZone(timeZone).toLocalDate().atStartOfDay(ZoneOffset.UTC).toInstant() else event.start
        val end = if (event.isAllDay) event.end.atZone(timeZone).toLocalDate().atStartOfDay(ZoneOffset.UTC).toInstant().coerceAtLeast(start.plusSeconds(86_400)) else event.end
        val values = ContentValues().apply {
            put(CalendarContract.Events.CALENDAR_ID, event.calendarId.toLong())
            put(CalendarContract.Events.TITLE, event.title)
            put(CalendarContract.Events.DTSTART, start.toEpochMilli())
            put(CalendarContract.Events.DTEND, end.toEpochMilli())
            put(CalendarContract.Events.ALL_DAY, if (event.isAllDay) 1 else 0)
            put(CalendarContract.Events.EVENT_TIMEZONE, zone.id)
            event.location?.let { put(CalendarContract.Events.EVENT_LOCATION, it) }
            event.notes?.let { put(CalendarContract.Events.DESCRIPTION, it) }
        }
        val uri = resolver.insert(CalendarContract.Events.CONTENT_URI, values) ?: throw IllegalStateException("Calendar insert returned no row")
        event.copy(id = ContentUris.parseId(uri).toString())
    }

    /** Deletes only this occurrence: a one-off event is removed, a repeating one gets a canceled exception. */
    override suspend fun delete(event: CalendarEvent) {
        withContext(Dispatchers.IO) {
            val eventUri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, event.id.toLong())
            val isRepeating = resolver.query(eventUri, arrayOf(CalendarContract.Events.RRULE), null, null, null)?.use { cursor ->
                cursor.moveToFirst() && !cursor.getString(0).isNullOrEmpty()
            } ?: false
            if (isRepeating) {
                val exception = ContentValues().apply {
                    put(CalendarContract.Events.ORIGINAL_INSTANCE_TIME, event.start.toEpochMilli())
                    put(CalendarContract.Events.STATUS, CalendarContract.Events.STATUS_CANCELED)
                }
                resolver.insert(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_EXCEPTION_URI, event.id.toLong()), exception)
            } else {
                resolver.delete(eventUri, null, null)
            }
        }
    }
}

/** Calendar backed by the device calendar. */
public fun dev.openchatui.ui.foundation.CapabilityViewRegistry.registerCalendar(
    context: Context,
    permissions: RuntimePermissionRequester? = null,
): List<dev.openchatui.core.ChatCapability> = registerCalendar(CalendarContractStore(context, permissions))
