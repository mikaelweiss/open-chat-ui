package dev.openchatui.health

import dev.openchatui.core.CapabilityContext
import dev.openchatui.core.CapabilityResult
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
import java.time.LocalDate
import java.time.ZoneId
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.floor
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Health metrics the connector can read. Read-only: this module never writes health data. */
public enum class HealthMetric(public val rawValue: String) {
    Steps("steps"),
    ActiveEnergy("activeEnergy"),
    WalkingRunningDistance("walkingRunningDistance"),
    FlightsClimbed("flightsClimbed"),
    HeartRate("heartRate"),
    RestingHeartRate("restingHeartRate");

    /** Lowercase phrase that reads naturally after "your", for example "Read your step count". */
    public val phrase: String
        get() = when (this) {
            Steps -> "step count"
            ActiveEnergy -> "active energy"
            WalkingRunningDistance -> "walking and running distance"
            FlightsClimbed -> "flights climbed"
            HeartRate -> "heart rate"
            RestingHeartRate -> "resting heart rate"
        }

    public val unitLabel: String
        get() = when (this) {
            Steps -> "steps"
            ActiveEnergy -> "kcal"
            WalkingRunningDistance -> "km"
            FlightsClimbed -> "flights"
            HeartRate, RestingHeartRate -> "bpm"
        }

    /** Daily totals for counts and energy, daily averages for heart rates. */
    public val isCumulative: Boolean
        get() = this != HeartRate && this != RestingHeartRate

    public companion object {
        public fun from(rawValue: String): HealthMetric? = entries.firstOrNull { it.rawValue == rawValue }
    }
}

/** A parsed Health tool call. Pure, so approval copy and limits can be tested without a data source. */
public data class HealthRequest(val metric: HealthMetric, val days: Int) {
    /** Plain-language description for the approval card, phrased to follow "<Assistant> wants to". */
    public val approvalSummary: String
        get() = "Read your ${metric.phrase} for ${if (days == 1) "today" else "the last $days days"}"

    public companion object {
        public const val MAXIMUM_DAYS: Int = 30

        public fun parse(toolName: String, argumentsJson: String): HealthRequest? {
            if (toolName != HealthCapability.READ_TOOL) return null
            val arguments = ToolArguments(argumentsJson)
            val metric = arguments.string("metric")?.let(HealthMetric::from) ?: return null
            return HealthRequest(metric, (arguments.int("days") ?: 7).coerceIn(1, MAXIMUM_DAYS))
        }
    }
}

/** One day's total (counts, energy, distance) or average (heart rates), in [HealthMetric.unitLabel] units. */
public data class DailyHealthValue(val date: LocalDate, val value: Double)

/**
 * Where health data comes from. Back it with Health Connect (`HealthConnectClient.aggregateGroupByPeriod`)
 * in the host app, so this module never links a health SDK or declares health permissions itself.
 */
public interface HealthDataProvider {
    /** Asks for read access to [metric] if needed. Return `false` when the person declines or it isn't installed. */
    public suspend fun requestReadAccess(metric: HealthMetric): Boolean

    /** Daily values from [start] through [end] inclusive, in the person's time zone. Days without data are left out. */
    public suspend fun dailyValues(metric: HealthMetric, start: LocalDate, end: LocalDate, zone: ZoneId): List<DailyHealthValue>
}

/** Reads daily health summaries through a host-supplied [HealthDataProvider]. Every tool asks first by default. */
public class HealthCapability(private val provider: HealthDataProvider? = null) : ChatCapability {
    override val id: String = CapabilityId.HEALTH
    override val displayName: String = "Health"
    override val systemImage: String = "heart.text.square"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.Ask

    override val tools: List<ChatToolDefinition> = listOf(
        ChatToolDefinition(
            READ_TOOL,
            "Read daily Health data: totals for steps, active energy, distance, and flights; averages for heart rate.",
            JsonSchemaValue.Object(
                linkedMapOf(
                    "metric" to JsonSchemaValue.String(enumValues = HealthMetric.entries.map { it.rawValue }),
                    "days" to JsonSchemaValue.Integer("How many days back to read, including today. 1 to 30. Defaults to 7."),
                ),
                required = listOf("metric"),
            ),
        ).readOnly(),
    )

    override fun approvalSummary(toolName: String, argumentsJson: String): String? = HealthRequest.parse(toolName, argumentsJson)?.approvalSummary

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val request = HealthRequest.parse(toolName, argumentsJson) ?: return CapabilityResult.failure("That Health data type isn't available.")
        val source = provider ?: return CapabilityResult.failure("Health data isn't set up in this app.")
        val today = context.now.atZone(context.timeZone).toLocalDate()
        val start = today.minusDays((request.days - 1).toLong())
        val values = try {
            if (!source.requestReadAccess(request.metric)) return CapabilityResult.failure("Health access is off for this app.")
            source.dailyValues(request.metric, start, today, context.timeZone)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            log.error("Health query failed: $error")
            return CapabilityResult.failure("Health data couldn't be read. Try again.")
        }
        val days = values
            .filter { !it.date.isBefore(start) && !it.date.isAfter(today) && it.value.isFinite() }
            .sortedBy { it.date }
            .map { JsonObject(mapOf("date" to JsonPrimitive(it.date.toString()), "value" to JsonPrimitive(floor(it.value * 10 + 0.5) / 10))) }
        val output = linkedMapOf<String, JsonValue>(
            "metric" to JsonPrimitive(request.metric.rawValue),
            "unit" to JsonPrimitive(request.metric.unitLabel),
            "days" to JsonArray(days),
        )
        if (days.isEmpty()) output["note"] = JsonPrimitive("No data was found for this period.")
        return CapabilityResult.json(JsonObject(output))
    }

    public companion object {
        public const val READ_TOOL: String = "read_health_data"
        private val log = OpenChatLog("Connectors.Health")
    }
}

/** Health has no custom card; its calls show as tool steps and approval cards. */
public fun CapabilityViewRegistry.registerHealth(provider: HealthDataProvider?): List<ChatCapability> = listOf(HealthCapability(provider))
