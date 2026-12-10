package dev.openchatui.reminders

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
import dev.openchatui.models.newItemId
import dev.openchatui.ui.foundation.CapabilityViewRegistry
import java.text.Normalizer
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** A parsed Reminders tool call. Pure, so approval copy and validation can be tested without a data source. */
public sealed interface ReminderRequest {
    public data class ListReminders(val listName: String?) : ReminderRequest

    public data class Create(val title: String, val notes: String?, val due: Instant?, val listName: String?, val priority: Int?) : ReminderRequest

    public data class Complete(val title: String) : ReminderRequest

    public data class Delete(val title: String) : ReminderRequest

    public enum class ParseError { UnknownTool, MissingTitle }

    public sealed interface ParseResult {
        public data class Success(val request: ReminderRequest) : ParseResult

        public data class Failure(val error: ParseError) : ParseResult
    }

    /** Plain-language description for the approval card, phrased to follow "<Assistant> wants to". */
    public fun approvalSummary(locale: Locale = Locale.getDefault(), timeZone: ZoneId = ZoneId.systemDefault()): String = when (this) {
        is ListReminders -> if (listName != null) "Read your ${CapabilityText.quoted(listName)} reminders" else "Read your reminders"
        is Create -> if (due != null) {
            "Add a reminder ${CapabilityText.quoted(title)} for ${CapabilityText.dayAndTime(due, locale, timeZone)}"
        } else {
            "Add a reminder ${CapabilityText.quoted(title)}"
        }
        is Complete -> "Mark the reminder ${CapabilityText.quoted(title)} as done"
        is Delete -> "Delete a reminder"
    }

    public companion object {
        public fun parse(toolName: String, argumentsJson: String): ParseResult {
            val arguments = ToolArguments(argumentsJson)
            val title = arguments.string("title")
            val request = when (toolName) {
                RemindersCapability.LIST_TOOL -> ListReminders(arguments.string("listName"))
                RemindersCapability.CREATE_TOOL -> Create(
                    title = title ?: return ParseResult.Failure(ParseError.MissingTitle),
                    notes = arguments.string("notes"),
                    due = arguments.date("due"),
                    listName = arguments.string("listName"),
                    priority = arguments.int("priority")?.coerceIn(0, 9),
                )
                RemindersCapability.COMPLETE_TOOL -> Complete(title ?: return ParseResult.Failure(ParseError.MissingTitle))
                RemindersCapability.DELETE_TOOL -> Delete(title ?: return ParseResult.Failure(ParseError.MissingTitle))
                else -> return ParseResult.Failure(ParseError.UnknownTool)
            }
            return ParseResult.Success(request)
        }

        /** Picks the item a title refers to: an exact match first, then the only partial match. Ignores case and accents. */
        public fun <Item> bestMatch(title: String, items: List<Item>, itemTitle: (Item) -> String): Item? {
            val needle = fold(title.trim())
            items.firstOrNull { fold(itemTitle(it)) == needle }?.let { return it }
            val partial = items.filter { fold(itemTitle(it)).contains(needle) }
            return partial.singleOrNull()
        }

        private val marks = Regex("\\p{Mn}+")

        internal fun fold(text: String): String = marks.replace(Normalizer.normalize(text, Normalizer.Form.NFD), "").lowercase(Locale.ROOT)
    }
}

/** A reminder as the connector sees it. */
public data class Reminder(
    val id: String = newItemId(),
    val title: String,
    val listName: String,
    val due: Instant? = null,
    /** 0 means none, 1 is highest, 9 is lowest. */
    val priority: Int = 0,
    val notes: String? = null,
    val isCompleted: Boolean = false,
)

/**
 * Where reminders live. Android has no system reminders store, so hosts back this with their own
 * task data or a task app's API. [InMemoryRemindersStore] works for demos and tests.
 */
public interface RemindersDataProvider {
    /** Asks for access if the source needs it. Return `false` when the person declines. */
    public suspend fun requestAccess(): Boolean = true

    public suspend fun listNames(): List<String>

    public val defaultListName: String?

    /** Incomplete reminders, from every list when [listName] is `null`. */
    public suspend fun incompleteReminders(listName: String?): List<Reminder>

    public suspend fun create(reminder: Reminder): Reminder

    public suspend fun complete(id: String)

    public suspend fun delete(id: String)
}

/** Keeps reminders for the life of the process. */
public class InMemoryRemindersStore(
    lists: List<String> = listOf("Reminders"),
    reminders: List<Reminder> = emptyList(),
) : RemindersDataProvider {
    private val lists = lists.toMutableList()
    private val items = reminders.toMutableList()

    override val defaultListName: String?
        get() = synchronized(items) { lists.firstOrNull() }

    override suspend fun listNames(): List<String> = synchronized(items) { lists.toList() }

    override suspend fun incompleteReminders(listName: String?): List<Reminder> = synchronized(items) {
        items.filter { !it.isCompleted && (listName == null || it.listName == listName) }
    }

    override suspend fun create(reminder: Reminder): Reminder = synchronized(items) {
        if (reminder.listName !in lists) lists.add(reminder.listName)
        items.add(reminder)
        reminder
    }

    override suspend fun complete(id: String) {
        synchronized(items) {
            val index = items.indexOfFirst { it.id == id }
            if (index >= 0) items[index] = items[index].copy(isCompleted = true)
        }
    }

    override suspend fun delete(id: String) {
        synchronized(items) { items.removeAll { it.id == id } }
    }
}

/** Reads and changes reminders through a host-supplied [RemindersDataProvider]. Every tool asks first by default. */
public class RemindersCapability(private val provider: RemindersDataProvider? = null) : ChatCapability {
    override val id: String = CapabilityId.REMINDERS
    override val displayName: String = "Reminders"
    override val systemImage: String = "checklist"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.Ask

    override val tools: List<ChatToolDefinition>
        get() {
            val title = JsonSchemaValue.String("The reminder's title, as the person said it.")
            return listOf(
                ChatToolDefinition(
                    LIST_TOOL,
                    "List incomplete reminders, optionally from one list.",
                    JsonSchemaValue.Object(mapOf("listName" to JsonSchemaValue.String("Reminders list name."))),
                ).readOnly(),
                ChatToolDefinition(
                    CREATE_TOOL,
                    "Add a reminder.",
                    JsonSchemaValue.Object(
                        linkedMapOf(
                            "title" to title,
                            "notes" to JsonSchemaValue.String(),
                            "due" to JsonSchemaValue.String("Due date and time in ISO 8601, for example 2026-12-10T09:00:00-08:00."),
                            "listName" to JsonSchemaValue.String("Reminders list name. Leave out to use the default list."),
                            "priority" to JsonSchemaValue.Integer("1 is high, 5 is medium, 9 is low. 0 means none."),
                        ),
                        required = listOf("title"),
                    ),
                ),
                ChatToolDefinition(COMPLETE_TOOL, "Mark an incomplete reminder as done.", JsonSchemaValue.Object(mapOf("title" to title), listOf("title"))),
                ChatToolDefinition(DELETE_TOOL, "Delete an incomplete reminder.", JsonSchemaValue.Object(mapOf("title" to title), listOf("title"))),
            )
        }

    override fun approvalSummary(toolName: String, argumentsJson: String): String? =
        (ReminderRequest.parse(toolName, argumentsJson) as? ReminderRequest.ParseResult.Success)?.request?.approvalSummary()

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val request = when (val parsed = ReminderRequest.parse(toolName, argumentsJson)) {
            is ReminderRequest.ParseResult.Success -> parsed.request
            is ReminderRequest.ParseResult.Failure -> return CapabilityResult.failure(
                if (parsed.error == ReminderRequest.ParseError.MissingTitle) "The reminder needs a title." else "This Reminders action isn't available.",
            )
        }
        val store = provider ?: return CapabilityResult.failure("Reminders aren't set up in this app.")
        return try {
            if (!store.requestAccess()) return CapabilityResult.failure("Reminders access is off. You can turn it on in Settings.")
            run(request, store)
        } catch (error: CancellationException) {
            throw error
        } catch (error: ListNotFound) {
            CapabilityResult.failure(error.message ?: "That list wasn't found.")
        } catch (error: Exception) {
            log.error("Reminders action failed: $error")
            CapabilityResult.failure("Reminders couldn't be updated. Try again.")
        }
    }

    private class ListNotFound(message: String) : Exception(message)

    private suspend fun resolveList(name: String?, store: RemindersDataProvider): String? {
        if (name == null) return null
        val names = store.listNames()
        return ReminderRequest.bestMatch(name, names) { it }
            ?: throw ListNotFound("There's no Reminders list called ${CapabilityText.quoted(name)}. Lists: ${names.joinToString(", ")}.")
    }

    private suspend fun run(request: ReminderRequest, store: RemindersDataProvider): CapabilityResult = when (request) {
        is ReminderRequest.ListReminders -> {
            val reminders = store.incompleteReminders(resolveList(request.listName, store)).sortedBy { it.due ?: Instant.MAX }
            val items = reminders.take(MAXIMUM_LISTED).map { reminder ->
                val item = linkedMapOf<String, JsonValue>("title" to JsonPrimitive(reminder.title), "list" to JsonPrimitive(reminder.listName))
                reminder.due?.let { item["due"] = JsonPrimitive(it.toString()) }
                if (reminder.priority > 0) item["priority"] = JsonPrimitive(reminder.priority)
                reminder.notes?.takeIf { it.isNotEmpty() }?.let { item["notes"] = JsonPrimitive(it) }
                JsonObject(item)
            }
            CapabilityResult.json(JsonObject(mapOf("count" to JsonPrimitive(reminders.size), "reminders" to JsonArray(items))))
        }
        is ReminderRequest.Create -> {
            val listName = resolveList(request.listName, store) ?: store.defaultListName
                ?: return CapabilityResult.failure("There's no Reminders list to add this to.")
            val saved = store.create(Reminder(title = request.title, listName = listName, due = request.due, priority = request.priority ?: 0, notes = request.notes))
            val output = linkedMapOf<String, JsonValue>("status" to JsonPrimitive("created"), "title" to JsonPrimitive(saved.title), "list" to JsonPrimitive(saved.listName))
            saved.due?.let { output["due"] = JsonPrimitive(it.toString()) }
            CapabilityResult.json(JsonObject(output))
        }
        is ReminderRequest.Complete, is ReminderRequest.Delete -> {
            val title = if (request is ReminderRequest.Complete) request.title else (request as ReminderRequest.Delete).title
            val match = ReminderRequest.bestMatch(title, store.incompleteReminders(null)) { it.title }
                ?: return CapabilityResult.failure("No incomplete reminder called ${CapabilityText.quoted(title)} was found.")
            if (request is ReminderRequest.Complete) {
                store.complete(match.id)
                CapabilityResult.json(JsonObject(mapOf("status" to JsonPrimitive("completed"), "title" to JsonPrimitive(match.title))))
            } else {
                store.delete(match.id)
                CapabilityResult.json(JsonObject(mapOf("status" to JsonPrimitive("deleted"), "title" to JsonPrimitive(match.title))))
            }
        }
    }

    public companion object {
        public const val LIST_TOOL: String = "list_reminders"
        public const val CREATE_TOOL: String = "create_reminder"
        public const val COMPLETE_TOOL: String = "complete_reminder"
        public const val DELETE_TOOL: String = "delete_reminder"
        internal const val MAXIMUM_LISTED = 50
        private val log = OpenChatLog("Connectors.Reminders")
    }
}

/** Reminders has no custom card; its calls show as tool steps and approval cards. */
public fun CapabilityViewRegistry.registerReminders(provider: RemindersDataProvider? = null): List<ChatCapability> =
    listOf(RemindersCapability(provider))
