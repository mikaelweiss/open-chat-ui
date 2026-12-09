package dev.openchatui.location

import dev.openchatui.core.CapabilityContext
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.doubleValue
import dev.openchatui.models.get
import dev.openchatui.models.parseJsonValue
import dev.openchatui.models.stringValue
import java.util.UUID
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test

private class FakeLocation(private val outcome: LocationProvider.Outcome) : LocationProvider {
    var lastPrecise: Boolean? = null

    override suspend fun currentLocation(precise: Boolean): LocationProvider.Outcome {
        lastPrecise = precise
        return outcome
    }
}

@DisplayName("Location connector")
class LocationCapabilityTest {
    private val context = CapabilityContext(conversationId = UUID.randomUUID())
    private val seattle = LocationReading(47.60621, -122.33207, 12.0)

    @Test
    @DisplayName("Asks before running by default")
    fun defaultsToAsk() {
        assertEquals(ApprovalPolicy.Ask, LocationCapability().defaultApprovalPolicy)
        assertEquals(CapabilityId.LOCATION, LocationCapability().id)
    }

    @Test
    @DisplayName("Approximate readings are rounded and sharing is described honestly")
    fun readings() {
        val approximate = seattle.rounded(precise = false)
        assertEquals(47.61, approximate.latitude)
        assertEquals(-122.33, approximate.longitude)
        assertEquals(1_000.0, approximate.accuracyMeters)
        assertEquals(seattle, seattle.rounded(precise = true))
        assertEquals("Share your current location with Jordan", LocationRequest.parse("share_location", """{"recipient":"Jordan"}""")?.approvalSummary)
        assertEquals(LocationRequest.Current(false), LocationRequest.parse("get_current_location", "{}"))
        assertEquals("Use your precise location", LocationRequest.parse("get_current_location", """{"precision":"precise"}""")?.approvalSummary)
        assertEquals("https://www.openstreetmap.org/?mlat=47.61&mlon=-122.33#map=16/47.61/-122.33", approximate.mapsUrl)
    }

    @Test
    @DisplayName("Approximate requests never return the exact coordinate")
    fun approximateOutput() = runTest {
        val provider = FakeLocation(LocationProvider.Outcome.Success(seattle))
        val result = LocationCapability(provider).execute("get_current_location", "{}", context)
        val json = parseJsonValue(result.output)!!
        assertEquals(false, provider.lastPrecise)
        assertEquals(47.61, json["latitude"]?.doubleValue)
        assertEquals(1_000.0, json["accuracyMeters"]?.doubleValue)
    }

    @Test
    @DisplayName("Sharing says nothing was sent")
    fun shareNote() = runTest {
        val result = LocationCapability(FakeLocation(LocationProvider.Outcome.Success(seattle))).execute("share_location", """{"recipient":"Jordan"}""", context)
        assertTrue(parseJsonValue(result.output)?.get("note")?.stringValue!!.contains("wasn't sent"))
    }

    @Test
    @DisplayName("Permission and availability failures use plain copy")
    fun failures() = runTest {
        val denied = LocationCapability(FakeLocation(LocationProvider.Outcome.Failure(LocationFailure.Denied))).execute("get_current_location", "{}", context)
        assertTrue(denied.isError)
        assertTrue(denied.output.contains("Location access is off"))
        assertTrue(LocationCapability().execute("get_current_location", "{}", context).output.contains("set up"))
        assertTrue(LocationCapability().execute("track_location", "{}", context).isError)
    }
}
