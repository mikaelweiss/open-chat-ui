package dev.openchatui.harness

import dev.openchatui.transports.ChatAuth
import dev.openchatui.transports.MockScenario
import dev.openchatui.transports.WireFormat
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test

@DisplayName("Harness launch extras")
class HarnessLaunchTest {
    @Test
    @DisplayName("All ten documented scenario names resolve and round-trip")
    fun scenarioNames() {
        val names = listOf(
            "empty", "incognito", "active-thread", "camera-drawer", "photos-drawer",
            "all-cards", "tool-approval", "artifacts-and-files", "workspace-shell", "live",
        )
        assertEquals(names, HarnessScenario.allCases.map { it.name })
        for (name in names) assertEquals(name, HarnessScenario.fromName(name).name)
        assertEquals(HarnessScenario.Live, HarnessScenario.fromName("  LIVE "))
        assertEquals(HarnessScenario.Mock(MockScenario.AllCards), HarnessScenario.fromName("All-Cards"))
    }

    @Test
    @DisplayName("Unknown or missing scenario names open the empty chat")
    fun unknownScenario() {
        assertEquals(HarnessScenario.Mock(MockScenario.Empty), HarnessScenario.fromName("nope"))
        assertEquals(HarnessScenario.Mock(MockScenario.Empty), HarnessScenario.fromName(""))
        assertEquals(HarnessScenario.Mock(MockScenario.Empty), HarnessScenario.fromName(null))
    }

    @Test
    @DisplayName("Appearance accepts light and dark; anything else follows the system")
    fun appearance() {
        assertEquals(HarnessAppearance.Light, HarnessAppearance.fromName("light"))
        assertEquals(HarnessAppearance.Dark, HarnessAppearance.fromName(" Dark "))
        assertNull(HarnessAppearance.fromName("dim"))
        assertNull(HarnessAppearance.fromName(null))
    }

    @Test
    @DisplayName("An intent without either extra changes nothing; one extra alone keeps the other unset")
    fun launchOptions() {
        assertNull(HarnessLaunchOptions.from { null })
        val appearanceOnly = HarnessLaunchOptions.from { if (it == HarnessLaunchOptions.APPEARANCE_EXTRA) "dark" else null }
        assertEquals(HarnessLaunchOptions(null, HarnessAppearance.Dark), appearanceOnly)
        val both = HarnessLaunchOptions.from { mapOf("scenario" to "tool-approval", "appearance" to "light")[it] }
        assertEquals(HarnessLaunchOptions(HarnessScenario.Mock(MockScenario.ToolApproval), HarnessAppearance.Light), both)
    }
}

@DisplayName("Live settings form")
class LiveSettingsFormTest {
    private val ready = LiveSettingsForm(apiKey = "key")

    @Test
    @DisplayName("Hosted providers need a key and a model before Connect works")
    fun hostedProviderRequirements() {
        assertEquals("Enter your OpenRouter API key.", LiveSettingsForm().missingField)
        assertEquals("Enter your OpenRouter API key.", LiveSettingsForm(apiKey = "   ").missingField)
        assertEquals("Enter a model name.", ready.copy(modelId = " ").missingField)
        assertNull(ready.missingField)
        val endpoint = requireNotNull(ready.makeEndpoint())
        assertEquals(ChatAuth.ApiKey("key"), endpoint.auth)
        assertEquals("OpenRouter · openai/gpt-oss-120b", ready.summary(endpoint))
    }

    @Test
    @DisplayName("Switching providers resets the model to that provider's default")
    fun providerDefaults() {
        assertEquals("gpt-5-mini", ready.withProvider(LiveProvider.OpenAi).modelId)
        assertEquals("", ready.withProvider(LiveProvider.CustomProxy).modelId)
    }

    @Test
    @DisplayName("A custom proxy needs an http or https URL with a host, but no key")
    fun customProxy() {
        val proxy = LiveSettingsForm(provider = LiveProvider.CustomProxy, modelId = "m", wireFormat = WireFormat.Auto)
        for (bad in listOf("", "example.com/v1", "ftp://example.com", "https://", "https://exa mple.com", "file:///etc")) {
            assertEquals("Enter a base URL that starts with https://.", proxy.copy(customBaseUrl = bad).missingField, bad)
            assertNull(proxy.copy(customBaseUrl = bad).makeEndpoint(), bad)
        }
        val endpoint = requireNotNull(proxy.copy(customBaseUrl = " https://example.com/v1 ").makeEndpoint())
        assertEquals("https://example.com/v1", endpoint.baseUrl)
        assertEquals(WireFormat.Auto, endpoint.wireFormat)
        assertEquals(ChatAuth.None, endpoint.auth)
        assertNull(proxy.copy(customBaseUrl = "http://10.0.2.2:8080/v1").missingField)
    }

    @Test
    @DisplayName("Remote dictation and Read Aloud providers need their own keys and voice IDs")
    fun audioRequirements() {
        assertEquals("Enter your Groq key for dictation.", ready.copy(speechToText = SpeechToTextChoice.Groq).missingField)
        assertNull(ready.copy(speechToText = SpeechToTextChoice.Groq, speechToTextKey = "g").missingField)
        assertEquals("Enter your Cartesia key for Read Aloud.", ready.copy(readAloud = ReadAloudChoice.Cartesia).missingField)
        assertEquals("Enter a Cartesia voice ID.", ready.copy(readAloud = ReadAloudChoice.Cartesia, readAloudKey = "c").missingField)
        assertNull(ready.copy(readAloud = ReadAloudChoice.OpenAi, readAloudKey = "o").missingField)
    }

    @Test
    @DisplayName("The form's description never includes keys")
    fun redactsKeys() {
        val text = ready.copy(apiKey = "sk-secret-1", speechToTextKey = "stt-secret-2", readAloudKey = "tts-secret-3").toString()
        assertFalse(text.contains("secret"))
    }
}
