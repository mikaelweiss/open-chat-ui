package dev.openchatui.providers

import dev.openchatui.models.ArtifactItem
import dev.openchatui.models.ChatError
import dev.openchatui.models.ChatStreamEvent
import dev.openchatui.models.FinishReason
import dev.openchatui.models.ItemStatus
import dev.openchatui.models.MessageItem
import dev.openchatui.models.MessagePart
import dev.openchatui.models.MessageRole
import dev.openchatui.models.OpenChatLog
import dev.openchatui.models.ReasoningEffort
import dev.openchatui.models.ReasoningItem
import dev.openchatui.models.TokenUsage
import dev.openchatui.models.ToolCallItem
import dev.openchatui.models.ToolResultItem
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
import dev.openchatui.transports.SseEvent
import dev.openchatui.transports.ToolChoice
import dev.openchatui.transports.UrlConnectionHttpClient
import dev.openchatui.transports.appendingEndpointPath
import dev.openchatui.transports.chatEvents
import dev.openchatui.transports.checkedStream
import dev.openchatui.transports.serverSentEvents
import java.time.Instant
import java.util.Base64
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.transformWhile
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/** How the transport asks Claude to think. */
public enum class AnthropicThinkingControl {
    /** `output_config.effort`, for Claude models from Opus 4.5 on. */
    Effort,

    /** Extended thinking with `budget_tokens`, for older models. */
    BudgetTokens,
}

/** Native Anthropic Messages API transport (`POST /v1/messages`) with extended thinking and tool use. */
public class AnthropicMessagesTransport(
    public val auth: AuthProvider,
    public val baseUrl: String = "https://api.anthropic.com/v1",
    public val apiVersion: String = "2023-06-01",
    public val maxTokens: Int = 8_192,
    public val thinkingControl: AnthropicThinkingControl = AnthropicThinkingControl.Effort,
    public val httpClient: HttpClient = UrlConnectionHttpClient(),
) : ChatTransport {
    override fun stream(request: ChatRequest): Flow<ChatStreamEvent> = chatEvents {
        val httpRequest = makeHttpRequest(request)
        val body = httpClient.checkedStream(httpRequest)
        val parser = AnthropicStreamParser()
        // Stop reading once message_stop arrives, even if the server keeps the connection open.
        body.serverSentEvents()
            .transformWhile { event ->
                for (output in parser.consume(event)) emit(output)
                !parser.isFinished
            }
            .collect { emit(it) }
        for (output in parser.finish()) emit(output)
    }

    public suspend fun makeHttpRequest(request: ChatRequest): HttpRequest {
        val body = requestBody(request, maxTokens, thinkingControl)
        val httpRequest = HttpRequest.jsonPost(
            url = baseUrl.appendingEndpointPath("messages"),
            body = body.jsonString().toByteArray(Charsets.UTF_8),
            accept = "text/event-stream",
            headers = mapOf("anthropic-version" to apiVersion),
        )
        return auth.authorize(httpRequest, AuthScheme.Anthropic)
    }

    public companion object {
        /** Prefix that marks a reasoning item's opaque blob as a `redacted_thinking` payload rather than a signature. */
        internal const val REDACTED_PREFIX: String = "anthropic-redacted:"

        /** Thinking budgets for models that predate the `effort` parameter. */
        public fun thinkingBudget(effort: ReasoningEffort?): Int? = when (effort) {
            ReasoningEffort.Minimal, ReasoningEffort.Low -> 2_048
            ReasoningEffort.Medium -> 8_192
            ReasoningEffort.High -> 24_576
            ReasoningEffort.XHigh, ReasoningEffort.Max -> 32_000
            ReasoningEffort.None, null -> null
        }

        /** The `output_config.effort` value. Anthropic has no "minimal", so it maps to "low". */
        public fun effortValue(effort: ReasoningEffort): String? = when (effort) {
            ReasoningEffort.None -> null
            ReasoningEffort.Minimal, ReasoningEffort.Low -> "low"
            ReasoningEffort.Medium -> "medium"
            ReasoningEffort.High -> "high"
            ReasoningEffort.XHigh -> "xhigh"
            ReasoningEffort.Max -> "max"
        }

        private class Turn(val role: String, val blocks: MutableList<JsonElement>)

        public fun requestBody(
            request: ChatRequest,
            maxTokens: Int,
            thinkingControl: AnthropicThinkingControl = AnthropicThinkingControl.Effort,
        ): JsonObject {
            val systemParts = mutableListOf<String>()
            request.instructions?.trim()?.takeIf { it.isNotEmpty() }?.let(systemParts::add)

            val turns = mutableListOf<Turn>()
            fun append(role: String, blocks: List<JsonElement>) {
                if (blocks.isEmpty()) return
                val last = turns.lastOrNull()
                if (last != null && last.role == role) last.blocks.addAll(blocks) else turns.add(Turn(role, blocks.toMutableList()))
            }

            val serverCallIds = request.items.serverToolCallIds
            for (item in request.items) {
                when (item) {
                    is MessageItem -> when (item.role) {
                        MessageRole.System, MessageRole.Developer -> {
                            val text = item.text.trim()
                            if (text.isNotEmpty()) systemParts.add(text)
                        }
                        MessageRole.User -> append("user", item.parts.mapNotNull(::userBlock))
                        MessageRole.Assistant -> {
                            val text = item.text
                            if (text.isNotBlank()) {
                                append("assistant", listOf(buildJsonObject { put("type", "text"); put("text", text) }))
                            }
                        }
                    }
                    is ReasoningItem -> {
                        val blob = item.encryptedContent
                        if (blob.isNullOrEmpty()) continue
                        val block = if (blob.startsWith(REDACTED_PREFIX)) {
                            buildJsonObject {
                                put("type", "redacted_thinking")
                                put("data", blob.removePrefix(REDACTED_PREFIX))
                            }
                        } else {
                            buildJsonObject {
                                put("type", "thinking")
                                put("thinking", item.content)
                                put("signature", blob)
                            }
                        }
                        append("assistant", listOf(block))
                    }
                    is ToolCallItem -> {
                        if (item.origin.isServerSide) continue
                        val input = item.arguments as? JsonObject ?: JsonObject(emptyMap())
                        append(
                            "assistant",
                            listOf(
                                buildJsonObject {
                                    put("type", "tool_use")
                                    put("id", item.callId)
                                    put("name", item.name)
                                    put("input", input)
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
                                    put("type", "tool_result")
                                    put("tool_use_id", item.callId)
                                    put("content", item.output)
                                    if (item.isError) put("is_error", true)
                                },
                            ),
                        )
                    }
                    is ArtifactItem -> continue
                }
            }

            val budget = if (thinkingControl == AnthropicThinkingControl.BudgetTokens) thinkingBudget(request.reasoningEffort) else null
            var tokens = request.maxOutputTokens ?: maxTokens
            if (budget != null && tokens <= budget) tokens = budget + 4_096

            return buildJsonObject {
                put("model", request.model)
                put("max_tokens", tokens)
                put("stream", true)
                putJsonArray("messages") {
                    for (turn in turns) {
                        add(
                            buildJsonObject {
                                put("role", turn.role)
                                put("content", JsonArray(turn.blocks))
                            },
                        )
                    }
                }
                if (systemParts.isNotEmpty()) put("system", systemParts.joinToString("\n\n"))
                if (request.tools.isNotEmpty()) {
                    putJsonArray("tools") {
                        for (tool in request.tools) {
                            add(
                                buildJsonObject {
                                    put("name", tool.name)
                                    put("description", tool.description)
                                    put("input_schema", tool.parameters.jsonValue)
                                },
                            )
                        }
                    }
                    putJsonObject("tool_choice") {
                        when (val choice = request.toolChoice) {
                            ToolChoice.Auto -> put("type", "auto")
                            ToolChoice.None -> put("type", "none")
                            ToolChoice.Required -> put("type", "any")
                            is ToolChoice.Function -> {
                                put("type", "tool")
                                put("name", choice.name)
                            }
                        }
                    }
                }
                when (thinkingControl) {
                    AnthropicThinkingControl.BudgetTokens -> if (budget != null) {
                        putJsonObject("thinking") {
                            put("type", "enabled")
                            put("budget_tokens", budget)
                        }
                    } else {
                        request.temperature?.let { put("temperature", it) }
                    }
                    AnthropicThinkingControl.Effort -> {
                        val effort = request.reasoningEffort?.let(::effortValue)
                        if (effort != null) {
                            // Thinking stays adaptive, the model default, which fixes the temperature.
                            putJsonObject("output_config") { put("effort", effort) }
                        } else {
                            if (request.reasoningEffort == ReasoningEffort.None) {
                                putJsonObject("thinking") { put("type", "disabled") }
                            }
                            request.temperature?.let { put("temperature", it) }
                        }
                    }
                }
            }
        }

        private fun userBlock(part: MessagePart): JsonElement? = when (part) {
            is MessagePart.Text -> if (part.text.isEmpty()) null else buildJsonObject { put("type", "text"); put("text", part.text) }
            is MessagePart.Image -> {
                val attachment = part.attachment
                val data = attachment.data
                val url = attachment.url
                when {
                    data != null -> buildJsonObject {
                        put("type", "image")
                        putJsonObject("source") {
                            put("type", "base64")
                            put("media_type", attachment.mimeType)
                            put("data", Base64.getEncoder().encodeToString(data))
                        }
                    }
                    url != null && url.startsWith("http") -> buildJsonObject {
                        put("type", "image")
                        putJsonObject("source") {
                            put("type", "url")
                            put("url", url)
                        }
                    }
                    else -> null
                }
            }
            is MessagePart.File -> {
                val attachment = part.attachment
                val data = attachment.data
                when {
                    data == null -> null
                    attachment.mimeType == "application/pdf" -> buildJsonObject {
                        put("type", "document")
                        putJsonObject("source") {
                            put("type", "base64")
                            put("media_type", "application/pdf")
                            put("data", Base64.getEncoder().encodeToString(data))
                        }
                        put("title", attachment.filename)
                    }
                    attachment.mimeType.startsWith("text/") || attachment.mimeType == "application/json" -> buildJsonObject {
                        put("type", "document")
                        putJsonObject("source") {
                            put("type", "text")
                            put("media_type", "text/plain")
                            put("data", String(data, Charsets.UTF_8))
                        }
                        put("title", attachment.filename)
                    }
                    else -> null
                }
            }
            is MessagePart.Audio, is MessagePart.Citation -> null
        }
    }
}

/** Converts Anthropic Messages SSE events into canonical [ChatStreamEvent]s. Not thread-safe; use one per stream. */
public class AnthropicStreamParser {
    private sealed interface Block {
        class Text(val itemId: String) : Block
        class Thinking(val itemId: String, var content: String, var signature: String, val startedAt: Instant) : Block
        class RedactedThinking(val itemId: String, val data: String) : Block
        class ToolUse(val itemId: String, val callId: String, val name: String, var arguments: String) : Block
        data object Other : Block
    }

    private var responseId: String? = null
    private val blocks = mutableMapOf<Int, Block>()
    private var usage = TokenUsage()
    private var finishReason = FinishReason.Stop

    public var isFinished: Boolean = false
        private set

    public fun consume(event: SseEvent): List<ChatStreamEvent> {
        if (isFinished) return emptyList()
        val json = parseJsonValue(event.data) as? JsonObject ?: return emptyList()
        val type = json["type"]?.stringValue ?: event.event ?: ""
        return when (type) {
            "message_start" -> {
                val message = json["message"]
                responseId = message?.get("id")?.stringValue
                val reported = message?.get("usage")
                reported?.get("input_tokens")?.intValue?.let { usage = usage.copy(inputTokens = it) }
                reported?.get("cache_read_input_tokens")?.intValue?.let { usage = usage.copy(cachedInputTokens = it) }
                reported?.get("output_tokens")?.intValue?.let { usage = usage.copy(outputTokens = it) }
                listOf(ChatStreamEvent.ResponseStarted(responseId, message?.get("model")?.stringValue))
            }
            "content_block_start" -> blockStart(json)
            "content_block_delta" -> blockDelta(json)
            "content_block_stop" -> blockStop(json)
            "message_delta" -> {
                json["delta"]?.get("stop_reason")?.stringValue?.let { finishReason = FinishReason.fromProvider(it) }
                json["usage"]?.get("output_tokens")?.intValue?.let { usage = usage.copy(outputTokens = it) }
                emptyList()
            }
            "message_stop" -> {
                isFinished = true
                listOf(ChatStreamEvent.Usage(usage), ChatStreamEvent.Completed(responseId, finishReason))
            }
            "error" -> {
                val errorType = json["error"]?.get("type")?.stringValue ?: "unknown"
                val message = json["error"]?.get("message")?.stringValue ?: ""
                log.error("Anthropic stream error $errorType: $message")
                throw ChatError(kind(errorType), "Anthropic $errorType: $message")
            }
            else -> emptyList()
        }
    }

    private fun blockStart(json: JsonObject): List<ChatStreamEvent> {
        val index = json["index"]?.intValue ?: return emptyList()
        val block = json["content_block"] ?: return emptyList()
        val itemId = "${responseId ?: "msg"}_$index"
        when (block["type"]?.stringValue) {
            "text" -> {
                blocks[index] = Block.Text(itemId)
                val text = block["text"]?.stringValue
                if (!text.isNullOrEmpty()) return listOf(ChatStreamEvent.TextDelta(itemId, text))
            }
            "thinking" -> {
                val initial = block["thinking"]?.stringValue ?: ""
                blocks[index] = Block.Thinking(itemId, initial, block["signature"]?.stringValue ?: "", Instant.now())
                if (initial.isNotEmpty()) return listOf(ChatStreamEvent.ReasoningTextDelta(itemId, initial))
            }
            "redacted_thinking" -> blocks[index] = Block.RedactedThinking(itemId, block["data"]?.stringValue ?: "")
            "tool_use" -> {
                val callId = block["id"]?.stringValue ?: itemId
                val name = block["name"]?.stringValue ?: ""
                blocks[index] = Block.ToolUse(callId, callId, name, "")
                return listOf(ChatStreamEvent.ToolCallStarted(callId, callId, name))
            }
            else -> blocks[index] = Block.Other
        }
        return emptyList()
    }

    private fun blockDelta(json: JsonObject): List<ChatStreamEvent> {
        val index = json["index"]?.intValue ?: return emptyList()
        val delta = json["delta"] ?: return emptyList()
        val block = blocks[index] ?: return emptyList()
        val deltaType = delta["type"]?.stringValue
        return when {
            block is Block.Text && deltaType == "text_delta" -> {
                val text = delta["text"]?.stringValue
                if (text.isNullOrEmpty()) emptyList() else listOf(ChatStreamEvent.TextDelta(block.itemId, text))
            }
            block is Block.Thinking && deltaType == "thinking_delta" -> {
                val text = delta["thinking"]?.stringValue
                if (text.isNullOrEmpty()) {
                    emptyList()
                } else {
                    block.content += text
                    listOf(ChatStreamEvent.ReasoningTextDelta(block.itemId, text))
                }
            }
            block is Block.Thinking && deltaType == "signature_delta" -> {
                block.signature += delta["signature"]?.stringValue ?: ""
                emptyList()
            }
            block is Block.ToolUse && deltaType == "input_json_delta" -> {
                val partial = delta["partial_json"]?.stringValue
                if (partial.isNullOrEmpty()) {
                    emptyList()
                } else {
                    block.arguments += partial
                    listOf(ChatStreamEvent.ToolCallArgumentsDelta(block.itemId, partial))
                }
            }
            else -> emptyList()
        }
    }

    private fun blockStop(json: JsonObject): List<ChatStreamEvent> {
        val index = json["index"]?.intValue ?: return emptyList()
        return when (val block = blocks.remove(index) ?: return emptyList()) {
            is Block.Thinking -> listOf(
                ChatStreamEvent.ReasoningCompleted(
                    ReasoningItem(
                        id = block.itemId,
                        content = block.content,
                        encryptedContent = block.signature.ifEmpty { null },
                        status = ItemStatus.Completed,
                        startedAt = block.startedAt,
                        completedAt = Instant.now(),
                    ),
                ),
            )
            is Block.RedactedThinking -> if (block.data.isEmpty()) {
                emptyList()
            } else {
                listOf(
                    ChatStreamEvent.ReasoningCompleted(
                        ReasoningItem(id = block.itemId, encryptedContent = AnthropicMessagesTransport.REDACTED_PREFIX + block.data),
                    ),
                )
            }
            is Block.ToolUse -> {
                val trimmed = block.arguments.trim()
                listOf(
                    ChatStreamEvent.ToolCallCompleted(
                        ToolCallItem(id = block.itemId, callId = block.callId, name = block.name, argumentsJson = trimmed.ifEmpty { "{}" }),
                    ),
                )
            }
            is Block.Text, Block.Other -> emptyList()
        }
    }

    /** Call when the byte stream ends. Throws if the response never completed. */
    public fun finish(): List<ChatStreamEvent> {
        if (!isFinished) throw ChatError(ChatError.Kind.InvalidResponse, "Anthropic stream ended before message_stop")
        return emptyList()
    }

    internal companion object {
        private val log = OpenChatLog("AnthropicMessagesTransport")

        fun kind(errorType: String): ChatError.Kind = when (errorType) {
            "overloaded_error", "api_error" -> ChatError.Kind.ServerUnavailable
            "rate_limit_error" -> ChatError.Kind.RateLimited
            "authentication_error" -> ChatError.Kind.Unauthorized
            "permission_error" -> ChatError.Kind.Forbidden
            "not_found_error" -> ChatError.Kind.NotFound
            "request_too_large" -> ChatError.Kind.ContextTooLong
            "invalid_request_error" -> ChatError.Kind.InvalidRequest
            else -> ChatError.Kind.Unknown
        }
    }
}
