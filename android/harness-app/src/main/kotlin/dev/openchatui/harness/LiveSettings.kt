package dev.openchatui.harness

import dev.openchatui.transports.ChatAuth
import dev.openchatui.transports.ChatEndpoint
import dev.openchatui.transports.WireFormat
import java.net.URI
import java.net.URISyntaxException

enum class LiveProvider(val title: String, val defaultModel: String) {
    OpenRouter("OpenRouter", "openai/gpt-oss-120b"),
    Baseten("Baseten", "openai/gpt-oss-120b"),
    Fireworks("Fireworks", "accounts/fireworks/models/gpt-oss-120b"),
    DeepInfra("DeepInfra", "openai/gpt-oss-120b"),
    OpenAi("OpenAI", "gpt-5-mini"),
    CustomProxy("Custom proxy", "");

    /** A custom proxy may sign requests itself, so its key is optional. */
    val requiresKey: Boolean
        get() = this != CustomProxy
}

enum class SpeechToTextChoice(val title: String) {
    Device("Android"),
    ElevenLabs("ElevenLabs"),
    Groq("Groq"),
    OpenAi("OpenAI"),
    Deepgram("Deepgram");

    val needsKey: Boolean
        get() = this != Device
}

enum class ReadAloudChoice(val title: String) {
    Device("Android"),
    ElevenLabs("ElevenLabs"),
    Groq("Groq"),
    OpenAi("OpenAI"),
    Cartesia("Cartesia");

    val needsKey: Boolean
        get() = this != Device

    val needsVoiceId: Boolean
        get() = this == ElevenLabs || this == Cartesia
}

/** What the Live settings sheet has filled in. Keys live only here and in the connection built from it. */
data class LiveSettingsForm(
    val provider: LiveProvider = LiveProvider.OpenRouter,
    val apiKey: String = "",
    val modelId: String = LiveProvider.OpenRouter.defaultModel,
    val customBaseUrl: String = "",
    val wireFormat: WireFormat = WireFormat.OpenResponses,
    val speechToText: SpeechToTextChoice = SpeechToTextChoice.Device,
    val speechToTextKey: String = "",
    val readAloud: ReadAloudChoice = ReadAloudChoice.Device,
    val readAloudKey: String = "",
    val readAloudVoiceId: String = "",
) {
    /** Switching providers resets the model to that provider's default. */
    fun withProvider(provider: LiveProvider): LiveSettingsForm = copy(provider = provider, modelId = provider.defaultModel)

    /** The custom proxy URL when it's an absolute `http` or `https` URL with a host. */
    val customUrl: String?
        get() {
            val text = customBaseUrl.trim()
            val uri = try {
                URI(text)
            } catch (_: URISyntaxException) {
                return null
            }
            val scheme = uri.scheme?.lowercase()
            if (scheme != "https" && scheme != "http") return null
            if (uri.host.isNullOrEmpty()) return null
            return text
        }

    /** What still needs filling in before Connect works, in plain words. */
    val missingField: String?
        get() = when {
            provider == LiveProvider.CustomProxy && customUrl == null -> "Enter a base URL that starts with https://."
            provider.requiresKey && apiKey.isBlank() -> "Enter your ${provider.title} API key."
            modelId.isBlank() -> "Enter a model name."
            speechToText.needsKey && speechToTextKey.isBlank() -> "Enter your ${speechToText.title} key for dictation."
            readAloud.needsKey && readAloudKey.isBlank() -> "Enter your ${readAloud.title} key for Read Aloud."
            readAloud.needsVoiceId && readAloudVoiceId.isBlank() -> "Enter a ${readAloud.title} voice ID."
            else -> null
        }

    fun makeEndpoint(): ChatEndpoint? {
        if (missingField != null) return null
        val key = apiKey.trim()
        val auth: ChatAuth = if (key.isEmpty()) ChatAuth.None else ChatAuth.ApiKey(key)
        val model = modelId.trim()
        return when (provider) {
            LiveProvider.OpenRouter -> ChatEndpoint.openRouter(auth, model, appName = "OpenChat Harness")
            LiveProvider.Baseten -> ChatEndpoint.baseten(auth, model)
            LiveProvider.Fireworks -> ChatEndpoint.fireworks(auth, model)
            LiveProvider.DeepInfra -> ChatEndpoint.deepInfra(auth, model)
            LiveProvider.OpenAi -> ChatEndpoint.openAI(auth, model)
            LiveProvider.CustomProxy -> customUrl?.let { ChatEndpoint.proxy(it, wireFormat, auth, model) }
        }
    }

    fun summary(endpoint: ChatEndpoint): String = "${provider.title} · ${endpoint.model}"

    /** Never includes keys, so a stray log line can't leak them. */
    override fun toString(): String = "LiveSettingsForm(provider=$provider, model=$modelId, speechToText=$speechToText, readAloud=$readAloud)"
}
