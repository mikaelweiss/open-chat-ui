package dev.openchatui.health

import dev.openchatui.core.CapabilityContext
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.PayloadCoding
import dev.openchatui.models.arrayValue
import dev.openchatui.models.get
import dev.openchatui.models.parseJsonValue
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.UUID
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test

private class FakeHealth(private val granted: Boolean = true) : HealthDataProvider {
    var requestedRange: Pair<LocalDate, LocalDate>? = null

    override suspend fun requestReadAccess(metric: HealthMetric): Boolean = granted

    override suspend fun dailyValues(metric: HealthMetric, start: LocalDate, end: LocalDate, zone: ZoneId): List<DailyHealthValue> {
        requestedRange = start to end
        return listOf(DailyHealthValue(end, 8_421.46), DailyHealthValue(start, 6_000.0), DailyHealthValue(end.plusDays(3), 1.0))
    }
}

@DisplayName("Health connector")
class HealthCapabilityTest {
    private val context = CapabilityContext(
        conversationId = UUID.randomUUID(),
        timeZone = ZoneOffset.UTC,
        now = PayloadCoding.parseDate("2026-12-08T12:00:00Z")!!,
    )

    @Test
    @DisplayName("Asks before running by default")
    fun defaultsToAsk() {
        assertEquals(ApprovalPolicy.Ask, HealthCapability().defaultApprovalPolicy)
        assertEquals(CapabilityId.HEALTH, HealthCapability().id)
    }

    @Test
    @DisplayName("Requests clamp the period and reject unknown metrics")
    fun parsing() {
        val request = HealthRequest.parse("read_health_data", """{"metric":"steps","days":400}""")
        assertEquals(HealthRequest.MAXIMUM_DAYS, request?.days)
        assertEquals("Read your step count for the last 30 days", request?.approvalSummary)
        assertNull(HealthRequest.parse("read_health_data", """{"metric":"blood_type"}"""))
        assertEquals("Read your heart rate for today", HealthRequest.parse("read_health_data", """{"metric":"heartRate","days":1}""")?.approvalSummary)
        assertEquals(1, HealthRequest.parse("read_health_data", """{"metric":"steps","days":-3}""")?.days)
    }

    @Test
    @DisplayName("Reads the requested days, sorted, rounded, and inside the period")
    fun reads() = runTest {
        val health = FakeHealth()
        val result = HealthCapability(health).execute("read_health_data", """{"metric":"steps","days":7}""", context)
        assertEquals(LocalDate.of(2026, 12, 2) to LocalDate.of(2026, 12, 8), health.requestedRange)
        val days = parseJsonValue(result.output)?.get("days")?.arrayValue!!
        assertEquals(2, days.size, "Values outside the period are dropped")
        assertTrue(result.output.contains("\"value\":8421.5"), result.output)
        assertTrue(result.output.indexOf("2026-12-02") < result.output.indexOf("2026-12-08"))
    }

    @Test
    @DisplayName("Declined access and missing setup fail in plain language")
    fun failures() = runTest {
        assertTrue(HealthCapability(FakeHealth(granted = false)).execute("read_health_data", """{"metric":"steps"}""", context).output.contains("access is off"))
        assertTrue(HealthCapability().execute("read_health_data", """{"metric":"steps"}""", context).output.contains("set up"))
    }
}
