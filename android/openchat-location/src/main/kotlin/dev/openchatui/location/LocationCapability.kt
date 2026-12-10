package dev.openchatui.location

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Looper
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
import dev.openchatui.ui.foundation.RuntimePermissionRequester
import dev.openchatui.ui.foundation.RuntimePermissions
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.math.floor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** A parsed Location tool call. Pure, so approval copy can be tested without location services. */
public sealed interface LocationRequest {
    public data class Current(val precise: Boolean) : LocationRequest

    public data class Share(val recipient: String?) : LocationRequest

    /** Plain-language description for the approval card, phrased to follow "<Assistant> wants to". */
    public val approvalSummary: String
        get() = when (this) {
            is Current -> if (precise) "Use your precise location" else "Use your approximate location"
            is Share -> if (recipient != null) "Share your current location with $recipient" else "Share your current location"
        }

    public companion object {
        public fun parse(toolName: String, argumentsJson: String): LocationRequest? {
            val arguments = ToolArguments(argumentsJson)
            return when (toolName) {
                LocationCapability.CURRENT_TOOL -> Current(arguments.string("precision") == "precise")
                LocationCapability.SHARE_TOOL -> Share(arguments.string("recipient"))
                else -> null
            }
        }
    }
}

/** A one-time location reading. */
public data class LocationReading(val latitude: Double, val longitude: Double, val accuracyMeters: Double) {
    /** Approximate readings keep two decimal places, about 1 km. */
    public fun rounded(precise: Boolean): LocationReading {
        if (precise) return this
        fun round2(value: Double): Double = floor(value * 100 + 0.5) / 100
        return LocationReading(round2(latitude), round2(longitude), maxOf(accuracyMeters, 1_000.0))
    }

    /** An OpenStreetMap link anyone can open, so a shared location doesn't depend on one maps app. */
    public val mapsUrl: String
        get() {
            val lat = String.format(Locale.ROOT, "%.5f", latitude).trimEnd('0').trimEnd('.')
            val lon = String.format(Locale.ROOT, "%.5f", longitude).trimEnd('0').trimEnd('.')
            return "https://www.openstreetmap.org/?mlat=$lat&mlon=$lon#map=16/$lat/$lon"
        }
}

public enum class LocationFailure(public val message: String) {
    Denied("Location access is off. You can turn it on in Settings > Location > App location permissions."),
    ServicesOff("Location is turned off on this device. Turn it on in Settings > Location."),
    Unavailable("The current location isn't available right now."),
    TimedOut("The location took too long to find. Try again."),
}

/** Supplies one location fix per call. [AndroidLocationProvider] uses `LocationManager`; tests use a fake. */
public interface LocationProvider {
    public sealed interface Outcome {
        public data class Success(val reading: LocationReading) : Outcome

        public data class Failure(val failure: LocationFailure) : Outcome
    }

    public suspend fun currentLocation(precise: Boolean): Outcome
}

/**
 * Reads the device location with `LocationManager`, once per call. Asks for coarse or fine
 * location through [permissions] the first time it's needed.
 */
public class AndroidLocationProvider(
    context: Context,
    private val permissions: RuntimePermissionRequester? = null,
    private val timeoutMillis: Long = 15_000,
) : LocationProvider {
    private val context = context.applicationContext
    private val log = OpenChatLog("Connectors.Location")

    override suspend fun currentLocation(precise: Boolean): LocationProvider.Outcome {
        val requested = if (precise) {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        } else {
            listOf(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        // Precise requests still work with approximate access; the reading is just less exact.
        val granted = RuntimePermissions.ensure(context, requested, permissions) ||
            RuntimePermissions.granted(context, listOf(Manifest.permission.ACCESS_COARSE_LOCATION))
        if (!granted) return LocationProvider.Outcome.Failure(LocationFailure.Denied)
        val manager = context.getSystemService(LocationManager::class.java)
            ?: return LocationProvider.Outcome.Failure(LocationFailure.Unavailable)
        if (!manager.isLocationEnabled) return LocationProvider.Outcome.Failure(LocationFailure.ServicesOff)
        val hasFine = RuntimePermissions.granted(context, listOf(Manifest.permission.ACCESS_FINE_LOCATION))
        val providers = buildList {
            if (hasFine && manager.isProviderEnabled(LocationManager.GPS_PROVIDER)) add(LocationManager.GPS_PROVIDER)
            if (manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) add(LocationManager.NETWORK_PROVIDER)
            if (Build.VERSION.SDK_INT >= 31 && manager.isProviderEnabled(LocationManager.FUSED_PROVIDER)) add(0, LocationManager.FUSED_PROVIDER)
        }
        if (providers.isEmpty()) return LocationProvider.Outcome.Failure(LocationFailure.ServicesOff)
        return try {
            val location = withTimeoutOrNull(timeoutMillis) { firstFix(manager, providers.first()) }
                ?: lastKnown(manager, providers)
                ?: return LocationProvider.Outcome.Failure(LocationFailure.TimedOut)
            LocationProvider.Outcome.Success(LocationReading(location.latitude, location.longitude, location.accuracy.toDouble()))
        } catch (error: SecurityException) {
            log.error("Location access was refused: $error")
            LocationProvider.Outcome.Failure(LocationFailure.Denied)
        } catch (error: IllegalArgumentException) {
            log.error("Location provider unavailable: $error")
            LocationProvider.Outcome.Failure(LocationFailure.Unavailable)
        }
    }

    @SuppressLint("MissingPermission")
    private fun lastKnown(manager: LocationManager, providers: List<String>): Location? =
        providers.mapNotNull { manager.getLastKnownLocation(it) }.maxByOrNull { it.time }

    @SuppressLint("MissingPermission")
    private suspend fun firstFix(manager: LocationManager, provider: String): Location? = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { continuation ->
            if (Build.VERSION.SDK_INT >= 30) {
                val signal = CancellationSignal()
                continuation.invokeOnCancellation { signal.cancel() }
                manager.getCurrentLocation(provider, signal, context.mainExecutor) { location -> continuation.resume(location) }
            } else {
                val listener = object : LocationListener {
                    override fun onLocationChanged(location: Location) {
                        manager.removeUpdates(this)
                        if (continuation.isActive) continuation.resume(location)
                    }
                }
                continuation.invokeOnCancellation { manager.removeUpdates(listener) }
                manager.requestLocationUpdates(provider, 0L, 0f, listener, Looper.getMainLooper())
            }
        }
    }
}

/** Reads the device location once per call. Every tool asks first by default. */
public class LocationCapability(private val provider: LocationProvider? = null) : ChatCapability {
    override val id: String = CapabilityId.LOCATION
    override val displayName: String = "Location"
    override val systemImage: String = "location"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.Ask

    override val tools: List<ChatToolDefinition> = listOf(
        ChatToolDefinition(
            CURRENT_TOOL,
            "Get the device's current location. Use approximate precision unless the task needs an exact spot.",
            JsonSchemaValue.Object(
                mapOf("precision" to JsonSchemaValue.String("How exact the location should be.", listOf("approximate", "precise"))),
            ),
        ).readOnly(),
        ChatToolDefinition(
            SHARE_TOOL,
            "Get the current location as a map link to put in a message for someone. This doesn't send anything by itself.",
            JsonSchemaValue.Object(mapOf("recipient" to JsonSchemaValue.String("Who the location is for."))),
        ),
    )

    override fun approvalSummary(toolName: String, argumentsJson: String): String? = LocationRequest.parse(toolName, argumentsJson)?.approvalSummary

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val request = LocationRequest.parse(toolName, argumentsJson) ?: return CapabilityResult.failure("This Location action isn't available.")
        val source = provider ?: return CapabilityResult.failure("Location isn't set up in this app.")
        val precise = when (request) {
            is LocationRequest.Current -> request.precise
            is LocationRequest.Share -> true
        }
        val reading = when (val outcome = source.currentLocation(precise)) {
            is LocationProvider.Outcome.Success -> outcome.reading.rounded(precise)
            is LocationProvider.Outcome.Failure -> return CapabilityResult.failure(outcome.failure.message)
        }
        val output = linkedMapOf<String, JsonValue>(
            "latitude" to JsonPrimitive(reading.latitude),
            "longitude" to JsonPrimitive(reading.longitude),
            "accuracyMeters" to JsonPrimitive(floor(reading.accuracyMeters + 0.5)),
            "mapsURL" to JsonPrimitive(reading.mapsUrl),
        )
        if (request is LocationRequest.Share) {
            output["note"] = JsonPrimitive("The location wasn't sent. Include the map link in a message to ${request.recipient ?: "them"}.")
        }
        return CapabilityResult.json(JsonObject(output))
    }

    public companion object {
        public const val CURRENT_TOOL: String = "get_current_location"
        public const val SHARE_TOOL: String = "share_location"
    }
}

/** Location has no custom card; its calls show as tool steps and approval cards. */
public fun CapabilityViewRegistry.registerLocation(provider: LocationProvider?): List<ChatCapability> = listOf(LocationCapability(provider))

/** Location backed by the device's `LocationManager`. */
public fun CapabilityViewRegistry.registerLocation(context: Context, permissions: RuntimePermissionRequester? = null): List<ChatCapability> =
    registerLocation(AndroidLocationProvider(context, permissions))
