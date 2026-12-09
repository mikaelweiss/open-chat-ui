package dev.openchatui.reminders

import dev.openchatui.core.CapabilityContext
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.PayloadCoding
import dev.openchatui.models.ToolApprovalState
import dev.openchatui.models.toolCall
import dev.openchatui.transports.MockScenario
import java.time.ZoneOffset
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test

@DisplayName("Reminders connector")
class RemindersCapabilityTest {
    private val context = CapabilityContext(conversationId = UUID.randomUUID())

    @Test
    @DisplayName("Asks before running by default")
    fun defaultsToAsk() {
        val capability = RemindersCapability()
        assertEquals(ApprovalPolicy.Ask, capability.defaultApprovalPolicy)
        assertEquals(CapabilityId.REMINDERS, capability.id)
        assertEquals(4, capability.tools.size)
    }

    @Test
    @DisplayName("The tool-approval fixture's reminder call matches the Reminders tool and summary")
    fun fixtureMatchesCapability() {
        val call = MockScenario.ToolApproval.seedConversations.first().items.mapNotNull { it.toolCall }.first { it.approval == ToolApprovalState.Pending }
        val capability = RemindersCapability()
        assertTrue(capability.tools.any { it.name == call.name })
        assertEquals(call.approvalSummary, capability.approvalSummary(call.name, call.argumentsJson))
    }

    @Test
    @DisplayName("Summaries read as an action after \"<Assistant> wants to\"")
    fun summaries() {
        val due = PayloadCoding.parseDate("2026-12-10T09:00:00Z")
        val create = ReminderRequest.Create("Call the dentist", null, due, null, null)
        assertEquals("Add a reminder \"Call the dentist\" for Thursday, Dec 10 at 9:00 AM", create.approvalSummary(Locale.US, ZoneOffset.UTC))
        assertEquals("Delete a reminder", ReminderRequest.Delete("x").approvalSummary())
        assertEquals("Mark the reminder \"Water plants\" as done", ReminderRequest.Complete("Water plants").approvalSummary())
        assertEquals("Read your reminders", ReminderRequest.ListReminders(null).approvalSummary())
        assertEquals("Read your \"Groceries\" reminders", ReminderRequest.ListReminders("Groceries").approvalSummary())
    }

    @Test
    @DisplayName("Parsing requires a title and clamps priority")
    fun parsing() {
        assertEquals(ReminderRequest.ParseResult.Failure(ReminderRequest.ParseError.MissingTitle), ReminderRequest.parse("create_reminder", """{"title":"  "}"""))
        assertEquals(ReminderRequest.ParseResult.Failure(ReminderRequest.ParseError.UnknownTool), ReminderRequest.parse("rename_reminder", "{}"))
        assertEquals(ReminderRequest.ParseResult.Failure(ReminderRequest.ParseError.MissingTitle), ReminderRequest.parse("delete_reminder", "not json"))
        val parsed = ReminderRequest.parse("create_reminder", """{"title":"A","priority":42}""") as ReminderRequest.ParseResult.Success
        assertEquals(9, (parsed.request as ReminderRequest.Create).priority)
        assertNull(RemindersCapability().approvalSummary("create_reminder", "{}"))
    }

    @Test
    @DisplayName("Title matching prefers exact matches and refuses ambiguous partial ones")
    fun titleMatching() {
        val titles = listOf("Call the dentist", "Call mom", "Water plants", "Café run")
        assertEquals("Call mom", ReminderRequest.bestMatch("call MOM", titles) { it })
        assertEquals("Water plants", ReminderRequest.bestMatch("plants", titles) { it })
        assertEquals("Café run", ReminderRequest.bestMatch("cafe RUN", titles) { it })
        assertNull(ReminderRequest.bestMatch("call", titles) { it })
        assertNull(ReminderRequest.bestMatch("groceries", titles) { it })
    }

    @Test
    @DisplayName("Without a data provider, tools say Reminders isn't set up")
    fun notConfigured() = runTest {
        val result = RemindersCapability().execute("list_reminders", "{}", context)
        assertTrue(result.isError)
        assertTrue(result.output.contains("set up"))
    }

    @Test
    @DisplayName("Create, list, complete, and delete work against a data provider")
    fun roundTrip() = runTest {
        val store = InMemoryRemindersStore(listOf("Reminders", "Groceries"))
        val capability = RemindersCapability(store)
        assertFalse(capability.execute("create_reminder", """{"title":"Buy milk","listName":"groceries"}""", context).isError)
        assertFalse(capability.execute("create_reminder", """{"title":"Call mom","due":"2026-12-10T09:00:00Z"}""", context).isError)
        assertEquals("Groceries", store.incompleteReminders(null).first { it.title == "Buy milk" }.listName)

        val listed = capability.execute("list_reminders", "{}", context)
        assertTrue(listed.output.contains("\"count\":2"), listed.output)

        val missingList = capability.execute("list_reminders", """{"listName":"Work"}""", context)
        assertTrue(missingList.isError)
        assertTrue(missingList.output.contains("Groceries"), "Names the lists that exist")

        assertFalse(capability.execute("complete_reminder", """{"title":"milk"}""", context).isError)
        assertEquals(listOf("Call mom"), store.incompleteReminders(null).map { it.title })
        assertFalse(capability.execute("delete_reminder", """{"title":"call mom"}""", context).isError)
        assertTrue(store.incompleteReminders(null).isEmpty())
        assertTrue(capability.execute("delete_reminder", """{"title":"anything"}""", context).isError)
    }
}
