package dev.openchatui.providers

import dev.openchatui.models.ArtifactItem
import dev.openchatui.models.ChatError
import dev.openchatui.models.ChatStreamEvent
import dev.openchatui.models.FinishReason
import dev.openchatui.models.ItemStatus
import dev.openchatui.models.JsonValue
import dev.openchatui.models.MessageItem
import dev.openchatui.models.MessagePart
import dev.openchatui.models.MessageRole
import dev.openchatui.models.OpenChatLog
import dev.openchatui.models.ReasoningEffort
import dev.openchatui.models.ReasoningItem
import dev.openchatui.models.TokenUsage
import dev.openchatui.models.ToolCallItem
import dev.openchatui.models.ToolResultItem
import dev.openchatui.models.arrayValue
import dev.openchatui.models.attachment
import dev.openchatui.models.boolValue
import dev.openchatui.models.get
import dev.openchatui.models.intValue
import dev.openchatui.models.jsonString
import dev.openchatui.models.parseJsonValue
import dev.openchatui.models.serverToolCallIds
import dev.openchatui.models.stringValue
import dev.openchatui.transports.AuthProvider
import dev.openchatui.transports.AuthScheme
import dev.openchatui.transports.ChatRequest
import dev.openchatui.transports.ChatTransport
import dev.openchatui.transports.HttpClient
import dev.openchatui.transports.HttpRequest
import dev.openchatui.transports.ToolChoice
import dev.openchatui.transports.UrlConnectionHttpClient
import dev.openchatui.transports.appendingEndpointPath
import dev.openchatui.transports.chatEvents
import dev.openchatui.transports.checkedData
import dev.openchatui.transports.checkedStream
import dev.openchatui.transports.serverSentEvents
import java.time.Instant
import java.util.Base64
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/** Native Gemini API transport (`generateContent` / `streamGenerateContent`) with thinking and function calling. */
public class GeminiTransport(
    public val auth: AuthProvider,
    public val baseUrl: String = "https://generativelanguage.googleapis.com/v1beta",
    public val streaming: Boolean = true,
    public val httpClient: HttpClient = UrlConnectionHttpClient(),
) : ChatTransport {
    override fun stream(request: ChatRequest): Flow<ChatStreamEvent> = chatEvents {
        val httpRequest = makeHttpRequest(request)
        val parser = GeminiResponseParser()
        if (streaming) {
            httpClient.checkedStream(httpRequest).serverSentEvents().collect { event ->
                if (event.isDone) return@collect
                val chunk = parseJsonValue(event.data) ?: return@collect
                for (output in parser.consume(chunk)) emit(output)
            }
        } else {
            val chunk = parseJsonValue(httpClient.checkedData(httpRequest))
                ?: throw ChatError(ChatError.Kind.InvalidResponse, "Gemini returned a body that is not JSON")
            for (output in parser.consume(chunk)) emit(output)
        }
        for (output in parser.finish()) emit(output)
    }

    public suspend fun makeHttpRequest(request: ChatRequest): HttpRequest {
        val model = request.model.removePrefix("models/")
        val method = if (streaming) "streamGenerateContent" else "generateContent"
        var url = baseUrl.appendingEndpointPath("models/$model:$method")
        if (streaming) url += "?alt=sse"
        val httpRequest = HttpRequest.jsonPost(
            url = url,
            body = requestBody(request).jsonString().toByteArray(Charsets.UTF_8),
            accept = if (streaming) "text/event-stream" else "application/json",
        )
        return auth.authorize(httpRequest, AuthScheme.Gemini)
    }

    public companion object {
        /** Thinking budgets for Gemini 2.x, which predates `thinkingLevel`. */
        public fun thinkingBudget(effort: ReasoningEffort?): Int? = when (effort) {
            ReasoningEffort.Minimal, ReasoningEffort.Low -> 1_024
            ReasoningEffort.Medium -> 8_192
            ReasoningEffort.High -> 24_576
            ReasoningEffort.XHigh, ReasoningEffort.Max -> 32_768
            ReasoningEffort.None -> 0
            null -> null
        }

        /**
         * The `thinkingLevel` value for Gemini 3 and later. Those models can't turn thinking off, so Off
         * becomes the lowest level, and Max becomes the highest.
         */
        public fun thinkingLevel(effort: ReasoningEffort): String = when (effort) {
            ReasoningEffort.None, ReasoningEffort.Minimal -> "minimal"
            ReasoningEffort.Low -> "low"
            ReasoningEffort.Medium -> "medium"
            ReasoningEffort.High -> "high"
            ReasoningEffort.XHigh, ReasoningEffort.Max -> "xhigh"
        }

        /** Gemini 1.x and 2.x take a token budget; later models take a named level. */
        public fun usesThinkingBudget(model: String): Boolean {
            val name = model.substringAfterLast('/')
            return name.startsWith("gemini-2") || name.startsWith("gemini-1")
        }

        private class Content(val role: String, val parts: MutableList<JsonElement>)

        public fun requestBody(request: ChatRequest): JsonObject {
            val systemParts = mutableListOf<String>()
            request.instructions?.trim()?.takeIf { it.isNotEmpty() }?.let(systemParts::add)

            val contents = mutableListOf<Content>()
            var pendingSignature: String? = null
            fun append(role: String, parts: List<JsonElement>) {
                if (parts.isEmpty()) return
                val updated = parts.toMutableList()
                val signature = pendingSignature
                val first = updated[0]
                if (role == "model" && signature != null && first is JsonObject) {
                    updated[0] = JsonObject(first + ("thoughtSignature" to JsonPrimitive(signature)))
                    pendingSignature = null
                }
                val last = contents.lastOrNull()
                if (last != null && last.role == role) last.parts.addAll(updated) else contents.add(Content(role, updated))
            }

            val serverCallIds = request.items.serverToolCallIds
            for (item in request.items) {
                when (item) {
                    is MessageItem -> when (item.role) {
                        MessageRole.System, MessageRole.Developer -> {
                            val text = item.text.trim()
                            if (text.isNotEmpty()) systemParts.add(text)
                        }
                        MessageRole.User -> append("user", item.parts.mapNotNull(::userPart))
                        MessageRole.Assistant -> {
                            val text = item.text
                            if (text.isNotEmpty()) append("model", listOf(buildJsonObject { put("text", text) }))
                        }
                    }
                    is ReasoningItem -> {
                        val signature = item.encryptedContent
                        if (!signature.isNullOrEmpty()) pendingSignature = signature
                    }
                    is ToolCallItem -> {
                        if (item.origin.isServerSide) continue
                        val args = item.arguments as? JsonObject ?: JsonObject(emptyMap())
                        append(
                            "model",
                            listOf(
                                buildJsonObject {
                                    putJsonObject("functionCall") {
                                        put("name", item.name)
                                        put("args", args)
                                    }
                                },
                            ),
                        )
                    }
                    is ToolResultItem -> {
                        if (item.callId in serverCallIds) continue
                        append(
                            "user",
                            listOf(
                                buildJsonObject {
                                    putJsonObject("functionResponse") {
                                        put("name", item.name)
                                        putJsonObject("response") { put("content", item.output) }
                                    }
                                },
                            ),
                        )
                    }
                    is ArtifactItem -> continue
                }
            }

            return buildJsonObject {
                putJsonArray("contents") {
                    for (content in contents) {
                        addJsonObject {
                            put("role", content.role)
                            put("parts", JsonArray(content.parts))
                        }
                    }
                }
                if (systemParts.isNotEmpty()) {
                    putJsonObject("systemInstruction") {
                        putJsonArray("parts") { addJsonObject { put("text", systemParts.joinToString("\n\n")) } }
                    }
                }
                if (request.tools.isNotEmpty()) {
                    putJsonArray("tools") {
                        addJsonObject {
                            putJsonArray("functionDeclarations") {
                                for (tool in request.tools) {
                                    addJsonObject {
                                        put("name", tool.name)
                                        put("description", tool.description)
                                        put("parameters", cleanSchema(tool.parameters.jsonValue))
                                    }
                                }
                            }
                        }
                    }
                    putJsonObject("toolConfig") {
                        putJsonObject("functionCallingConfig") {
                            when (val choice = request.toolChoice) {
                                ToolChoice.Auto -> put("mode", "AUTO")
                                ToolChoice.None -> put("mode", "NONE")
                                ToolChoice.Required -> put("mode", "ANY")
                                is ToolChoice.Function -> {
                                    put("mode", "ANY")
                                    putJsonArray("allowedFunctionNames") { add(choice.name) }
                                }
                            }
                        }
                    }
                }
                val generationConfig = buildJsonObject {
                    request.reasoningEffort?.let { effort ->
                        if (usesThinkingBudget(request.model)) {
                            thinkingBudget(effort)?.let { budget ->
                                putJsonObject("thinkingConfig") {
                                    put("thinkingBudget", budget)
                                    put("includeThoughts", budget > 0)
                                }
                            }
                        } else {
                            putJsonObject("thinkingConfig") {
                                put("thinkingLevel", thinkingLevel(effort))
                                put("includeThoughts", true)
                            }
                        }
                    }
                    request.temperature?.let { put("temperature", it) }
                    request.maxOutputTokens?.let { put("maxOutputTokens", it) }
                }
                if (generationConfig.isNotEmpty()) put("generationConfig", generationConfig)
            }
        }

        private val unsupportedSchemaKeys = setOf("additionalProperties", "strict", "\$schema")

        /** Removes JSON Schema keywords Gemini rejects. Property names inside `properties` are kept as is. */
        internal fun cleanSchema(schema: JsonValue): JsonValue = when (schema) {
            is JsonObject -> JsonObject(
                schema.filterKeys { it !in unsupportedSchemaKeys }.mapValues { (key, value) ->
                    if (key == "properties" && value is JsonObject) {
                        JsonObject(value.mapValues { cleanSchema(it.value) })
                    } else {
                        cleanSchema(value)
                    }
                },
            )
            is JsonArray -> JsonArray(schema.map(::cleanSchema))
            else -> schema
        }

        private fun userPart(part: MessagePart): JsonElement? = when (part) {
            is MessagePart.Text -> if (part.text.isEmpty()) null else buildJsonObject { put("text", part.text) }
            is MessagePart.Image, is MessagePart.File, is MessagePart.Audio -> {
                val attachment = part.attachment
                val data = attachment?.data
                if (attachment == null || data == null) {
                    null
                } else {
                    buildJsonObject {
                        putJsonObject("inlineData") {
                            put("mimeType", attachment.mimeType)
                            put("data", Base64.getEncoder().encodeToString(data))
                        }
                    }
                }
            }
            is MessagePart.Citation -> null
        }
    }
}

/** Converts Gemini `GenerateContentResponse` chunks into canonical [ChatStreamEvent]s. Not thread-safe; use one per stream. */
public class GeminiResponseParser {
    private var responseKey: String? = null
    private var startedResponse = false
    private var reasoningIndex = 0
    private var reasoningText = ""
    private var reasoningStartedAt: Instant? = null
    private var callCount = 0
    private var usage: TokenUsage? = null
    private var finishReason: FinishReason? = null

    private val key: String
        get() = responseKey ?: "gemini"

    private val reasoningItemId: String
        get() = "${key}_reasoning_$reasoningIndex"

    public fun consume(chunk: JsonValue): List<ChatStreamEvent> {
        chunk["error"]?.let { error ->
            val code = error["code"]?.intValue ?: 0
            val message = error["message"]?.stringValue ?: ""
            log.error("Gemini error $code: $message")
            throw if (code > 0) ChatError.http(code, message) else ChatError(ChatError.Kind.Unknown, "Gemini error: $message")
        }
        chunk["promptFeedback"]?.get("blockReason")?.stringValue?.let { reason ->
            throw ChatError(ChatError.Kind.ContentFiltered, "Gemini blocked the prompt: $reason")
        }

        val events = mutableListOf<ChatStreamEvent>()
        if (!startedResponse) {
            startedResponse = true
            responseKey = chunk["responseId"]?.stringValue
            events.add(ChatStreamEvent.ResponseStarted(responseKey, chunk["modelVersion"]?.stringValue))
        }

        chunk["usageMetadata"]?.let { metadata ->
            val thoughts = metadata["thoughtsTokenCount"]?.intValue ?: 0
            usage = TokenUsage(
                inputTokens = metadata["promptTokenCount"]?.intValue ?: 0,
                outputTokens = (metadata["candidatesTokenCount"]?.intValue ?: 0) + thoughts,
                reasoningTokens = thoughts,
                cachedInputTokens = metadata["cachedContentTokenCount"]?.intValue ?: 0,
            )
        }

        val candidate = chunk["candidates"]?.get(0) ?: return events
        for (part in candidate["content"]?.get("parts")?.arrayValue.orEmpty()) {
            val signature = part["thoughtSignature"]?.stringValue
            if (part["thought"]?.boolValue == true) {
                val text = part["text"]?.stringValue
                if (!text.isNullOrEmpty()) {
                    if (reasoningStartedAt == null) reasoningStartedAt = Instant.now()
                    reasoningText += text
                    events.add(ChatStreamEvent.ReasoningSummaryDelta(reasoningItemId, text))
                }
                continue
            }
            // A signature on a non-thought part closes the current reasoning so it precedes that part in history.
            if (signature != null || (reasoningStartedAt != null && (part["text"] != null || part["functionCall"] != null))) {
                completeReasoning(signature)?.let(events::add)
            }
            val call = part["functionCall"]
            val text = part["text"]?.stringValue
            if (call != null) {
                val name = call["name"]?.stringValue ?: ""
                val callId = call["id"]?.stringValue ?: "${key}_call_$callCount"
                callCount += 1
                val args = call["args"] ?: JsonObject(emptyMap())
                events.add(ChatStreamEvent.ToolCallStarted(callId, callId, name))
                events.add(ChatStreamEvent.ToolCallCompleted(ToolCallItem(id = callId, callId = callId, name = name, argumentsJson = args.jsonString())))
            } else if (!text.isNullOrEmpty()) {
                events.add(ChatStreamEvent.TextDelta("${key}_text", text))
            }
        }
        candidate["finishReason"]?.stringValue?.let { finishReason = FinishReason.fromProvider(it) }
        return events
    }

    public fun finish(): List<ChatStreamEvent> {
        if (!startedResponse) throw ChatError(ChatError.Kind.InvalidResponse, "Gemini stream ended without any response")
        val events = mutableListOf<ChatStreamEvent>()
        completeReasoning(null)?.let(events::add)
        usage?.let { events.add(ChatStreamEvent.Usage(it)) }
        var reason = finishReason ?: FinishReason.Stop
        if (reason == FinishReason.Stop && callCount > 0) reason = FinishReason.ToolCalls
        events.add(ChatStreamEvent.Completed(responseKey, reason))
        return events
    }

    private fun completeReasoning(signature: String?): ChatStreamEvent? {
        if (reasoningStartedAt == null && signature == null) return null
        val item = ReasoningItem(
            id = reasoningItemId,
            summary = if (reasoningText.isEmpty()) emptyList() else listOf(reasoningText),
            encryptedContent = signature,
            status = ItemStatus.Completed,
            startedAt = reasoningStartedAt ?: Instant.now(),
            completedAt = Instant.now(),
        )
        reasoningIndex += 1
        reasoningText = ""
        reasoningStartedAt = null
        return ChatStreamEvent.ReasoningCompleted(item)
    }

    private companion object {
        val log = OpenChatLog("GeminiTransport")
    }
}
