package dev.openchatui.providers

import dev.openchatui.models.ChatAttachment
import dev.openchatui.models.ChatError
import dev.openchatui.models.ChatStreamEvent
import dev.openchatui.models.ChatToolDefinition
import dev.openchatui.models.FinishReason
import dev.openchatui.models.JsonSchemaValue
import dev.openchatui.models.MessageItem
import dev.openchatui.models.MessagePart
import dev.openchatui.models.MessageRole
import dev.openchatui.models.ReasoningEffort
import dev.openchatui.models.ReasoningItem
import dev.openchatui.models.TokenUsage
import dev.openchatui.models.ToolCallItem
import dev.openchatui.models.ToolOrigin
import dev.openchatui.models.ToolResultItem
import dev.openchatui.models.arrayValue
import dev.openchatui.models.boolValue
import dev.openchatui.models.doubleValue
import dev.openchatui.models.get
import dev.openchatui.models.intValue
import dev.openchatui.models.parseJsonValue
import dev.openchatui.models.stringValue
import dev.openchatui.transports.ChatAuth
import dev.openchatui.transports.ChatRequest
import dev.openchatui.transports.MockHttpClient
import dev.openchatui.transports.MockHttpResponse
import dev.openchatui.transports.SseEvent
import java.util.Base64
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource

class AnthropicMessagesTransportTest {
    private fun transport(client: MockHttpClient) = AnthropicMessagesTransport(ChatAuth.ApiKey("sk-ant-test"), httpClient = client)

    /** Projection without timestamps so runs can be compared. */
    private fun describe(events: List<ChatStreamEvent>): List<String> = events.map { event ->
        if (event is ChatStreamEvent.ReasoningCompleted) {
            "reasoningCompleted(${event.item.id}, ${event.item.content}, ${event.item.encryptedContent})"
        } else {
            event.toString()
        }
    }

    // Request encoding

    @Test
    fun requestBodyMapsHistoryAndMergesConsecutiveRoles() {
        val image = ChatAttachment(kind = ChatAttachment.Kind.Image, filename = "a.png", mimeType = "image/png", data = byteArrayOf(1, 2, 3))
        val request = ChatRequest(
            model = "claude-test",
            items = listOf(
                MessageItem(role = MessageRole.System, text = "Be brief."),
                MessageItem(role = MessageRole.User, parts = listOf(MessagePart.Text("What is in this picture?"), MessagePart.Image(image))),
                MessageItem(role = MessageRole.User, text = "And the weather?"),
                ReasoningItem(content = "Need the tool.", encryptedContent = "sig-1"),
                ReasoningItem(content = "Unsigned reasoning must not be replayed."),
                MessageItem(role = MessageRole.Assistant, text = "Let me check."),
                ToolCallItem(callId = "toolu_1", name = "get_weather", argumentsJson = """{"city":"Oslo"}"""),
                ToolResultItem(callId = "toolu_1", name = "get_weather", output = """{"temp":3}"""),
                MessageItem(role = MessageRole.User, text = "Thanks"),
            ),
            instructions = "You are helpful.",
            tools = listOf(
                ChatToolDefinition(
                    name = "get_weather",
                    description = "Weather",
                    parameters = JsonSchemaValue.Object(mapOf("city" to JsonSchemaValue.String()), required = listOf("city")),
                ),
            ),
        )
        val body = AnthropicMessagesTransport.requestBody(request, maxTokens = 1_000)

        assertEquals("You are helpful.\n\nBe brief.", body["system"]?.stringValue)
        assertEquals(true, body["stream"]?.boolValue)
        assertEquals(1_000, body["max_tokens"]?.intValue)
        assertNull(body["thinking"])

        val messages = body["messages"]!!.arrayValue!!
        assertEquals(listOf("user", "assistant", "user"), messages.map { it["role"]?.stringValue })

        val firstUser = messages[0]["content"]!!.arrayValue!!
        assertEquals(listOf("text", "image", "text"), firstUser.map { it["type"]?.stringValue })
        assertEquals("image/png", firstUser[1]["source"]?.get("media_type")?.stringValue)
        assertEquals(Base64.getEncoder().encodeToString(byteArrayOf(1, 2, 3)), firstUser[1]["source"]?.get("data")?.stringValue)

        val assistant = messages[1]["content"]!!.arrayValue!!
        assertEquals(listOf("thinking", "text", "tool_use"), assistant.map { it["type"]?.stringValue })
        assertEquals("sig-1", assistant[0]["signature"]?.stringValue)
        assertEquals("Need the tool.", assistant[0]["thinking"]?.stringValue)
        assertEquals("toolu_1", assistant[2]["id"]?.stringValue)
        assertEquals("Oslo", assistant[2]["input"]?.get("city")?.stringValue)

        val lastUser = messages[2]["content"]!!.arrayValue!!
        assertEquals(listOf("tool_result", "text"), lastUser.map { it["type"]?.stringValue })
        assertEquals("toolu_1", lastUser[0]["tool_use_id"]?.stringValue)
        assertNull(lastUser[0]["is_error"])

        val tool = body["tools"]?.get(0)!!
        assertEquals("get_weather", tool["name"]?.stringValue)
        assertEquals(parseJsonValue("""["city"]"""), tool["input_schema"]?.get("required"))
        assertEquals("auto", body["tool_choice"]?.get("type")?.stringValue)
    }

    @Test
    fun malformedToolArgumentsBecomeEmptyInputObject() {
        val request = ChatRequest(
            model = "m",
            items = listOf(
                MessageItem(role = MessageRole.User, text = "Hi"),
                ToolCallItem(callId = "t1", name = "x", argumentsJson = "{not json"),
                ToolResultItem(callId = "t1", name = "x", output = "failed", isError = true),
            ),
        )
        val messages = AnthropicMessagesTransport.requestBody(request, maxTokens = 100)["messages"]!!.arrayValue!!
        assertEquals(JsonObject(emptyMap()), messages[1]["content"]?.get(0)?.get("input"))
        assertEquals(true, messages[2]["content"]?.get(0)?.get("is_error")?.boolValue)
    }

    @Test
    fun serverSideToolCallsAndOutputsAreNotReplayed() {
        val request = ChatRequest(
            model = "m",
            items = listOf(
                MessageItem(role = MessageRole.User, text = "Search"),
                ToolCallItem(id = "ws_1", callId = "ws_1", name = "web_search", argumentsJson = "{}", origin = ToolOrigin.Server),
                ToolResultItem(callId = "ws_1", name = "web_search", output = "hits"),
                ToolCallItem(id = "mcp_1", callId = "mcp_1", name = "lookup", argumentsJson = "{}", origin = ToolOrigin.Mcp("docs")),
                ToolResultItem(callId = "mcp_1", name = "lookup", output = "pages"),
                MessageItem(role = MessageRole.Assistant, text = "Here is what I found."),
            ),
        )
        val messages = AnthropicMessagesTransport.requestBody(request, maxTokens = 100)["messages"]!!.arrayValue!!
        assertEquals(listOf("user", "assistant"), messages.map { it["role"]?.stringValue })
        val types = messages.flatMap { message -> message["content"]!!.arrayValue!!.map { it["type"]?.stringValue } }
        assertFalse(types.contains("tool_use"))
        assertFalse(types.contains("tool_result"))
    }

    @Test
    fun effortGoesInOutputConfig() {
        val request = ChatRequest(
            model = "m",
            items = listOf(MessageItem(role = MessageRole.User, text = "Hi")),
            reasoningEffort = ReasoningEffort.Max,
            temperature = 0.7,
        )
        val body = AnthropicMessagesTransport.requestBody(request, maxTokens = 8_192)
        assertEquals("max", body["output_config"]?.get("effort")?.stringValue)
        assertNull(body["thinking"])
        assertNull(body["temperature"])
        assertEquals(8_192, body["max_tokens"]?.intValue)

        val minimal = request.copy(reasoningEffort = ReasoningEffort.Minimal)
        assertEquals("low", AnthropicMessagesTransport.requestBody(minimal, 8_192)["output_config"]?.get("effort")?.stringValue)

        val off = request.copy(reasoningEffort = ReasoningEffort.None)
        val offBody = AnthropicMessagesTransport.requestBody(off, 8_192)
        assertEquals("disabled", offBody["thinking"]?.get("type")?.stringValue)
        assertEquals(0.7, offBody["temperature"]?.doubleValue)
    }

    @Test
    fun thinkingBudgetRaisesMaxTokensAndDropsTemperature() {
        val request = ChatRequest(
            model = "m",
            items = listOf(MessageItem(role = MessageRole.User, text = "Hi")),
            reasoningEffort = ReasoningEffort.High,
            temperature = 0.7,
        )
        val body = AnthropicMessagesTransport.requestBody(request, maxTokens = 8_192, AnthropicThinkingControl.BudgetTokens)
        assertEquals("enabled", body["thinking"]?.get("type")?.stringValue)
        assertEquals(24_576, body["thinking"]?.get("budget_tokens")?.intValue)
        assertTrue((body["max_tokens"]?.intValue ?: 0) > 24_576)
        assertNull(body["temperature"])

        val off = ChatRequest(model = "m", items = emptyList(), reasoningEffort = ReasoningEffort.None, temperature = 0.7)
        val offBody = AnthropicMessagesTransport.requestBody(off, maxTokens = 512, AnthropicThinkingControl.BudgetTokens)
        assertNull(offBody["thinking"])
        assertEquals(0.7, offBody["temperature"]?.doubleValue)
    }

    @Test
    fun sendsAuthAndVersionHeadersToMessagesEndpoint() = runTest {
        val client = MockHttpClient(MockHttpResponse(text = RECORDED_STREAM))
        ProviderTestSupport.collect(transport(client).stream(ChatRequest("claude-test", listOf(MessageItem(role = MessageRole.User, text = "Hi")))))
        val sent = client.requests.single()
        assertEquals("https://api.anthropic.com/v1/messages", sent.url)
        assertEquals("POST", sent.method)
        assertEquals("sk-ant-test", sent.header("x-api-key"))
        assertEquals("2023-06-01", sent.header("anthropic-version"))
        assertNull(sent.header("Authorization"))
        assertEquals("claude-test", sent.jsonBody?.get("model")?.stringValue)
    }

    // Stream parsing

    @Test
    fun parsesThinkingTextAndSplitToolUse() = runTest {
        val events = ProviderTestSupport.collect(transport(MockHttpClient(MockHttpResponse(text = RECORDED_STREAM))).stream(ChatRequest("m", emptyList())))

        assertEquals(ChatStreamEvent.ResponseStarted("msg_01", "claude-test"), events.first())

        val reasoning = events.filterIsInstance<ChatStreamEvent.ReasoningCompleted>().map { it.item }
        assertEquals(1, reasoning.size)
        assertEquals("The user wants the weather. I should call the tool.", reasoning.single().content)
        assertEquals("sig-abc", reasoning.single().encryptedContent)

        assertEquals("Checking the weather in Zürich for you.", ProviderTestSupport.text(events))

        assertTrue(events.contains(ChatStreamEvent.ToolCallStarted("toolu_01", "toolu_01", "get_weather")))
        val call = ProviderTestSupport.completedCalls(events).single()
        assertEquals("toolu_01", call.callId)
        assertEquals("Zürich", call.arguments?.get("city")?.stringValue)
        assertEquals(ToolOrigin.Client, call.origin)

        assertTrue(events.contains(ChatStreamEvent.Usage(TokenUsage(inputTokens = 42, outputTokens = 87, cachedInputTokens = 10))))
        assertEquals(ChatStreamEvent.Completed("msg_01", FinishReason.ToolCalls), events.last())
    }

    @ParameterizedTest
    @ValueSource(ints = [1, 2, 3, 7, 64])
    fun chunkBoundariesDoNotChangeEvents(chunkSize: Int) = runTest {
        val whole = RECORDED_STREAM.toByteArray()
        val baseline = ProviderTestSupport.collect(transport(MockHttpClient(MockHttpResponse(body = whole))).stream(ChatRequest("m", emptyList())))
        val split = ProviderTestSupport.collect(
            transport(MockHttpClient(MockHttpResponse(chunks = ProviderTestSupport.chunks(whole, chunkSize)))).stream(ChatRequest("m", emptyList())),
        )
        assertEquals(describe(baseline), describe(split))
    }

    @Test
    fun errorEventMapsToPlainLanguageError() = runTest {
        val stream = """
            event: message_start
            data: {"type":"message_start","message":{"id":"msg_02","model":"m","usage":{"input_tokens":1}}}

            event: error
            data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}

        """.trimIndent() + "\n"
        val error = assertThrows<ChatError> {
            ProviderTestSupport.collect(transport(MockHttpClient(MockHttpResponse(text = stream))).stream(ChatRequest("m", emptyList())))
        }
        assertEquals(ChatError.Kind.ServerUnavailable, error.kind)
        assertTrue(error.diagnosticMessage.contains("overloaded_error"))
        assertFalse(error.userMessage.lowercase().contains("overloaded"))
    }

    @Test
    fun httpFailureMapsToChatError() = runTest {
        val client = MockHttpClient(MockHttpResponse(status = 401, text = """{"type":"error","error":{"type":"authentication_error"}}"""))
        val error = assertThrows<ChatError> { ProviderTestSupport.collect(transport(client).stream(ChatRequest("m", emptyList()))) }
        assertEquals(ChatError.Kind.Unauthorized, error.kind)
        assertEquals(401, error.httpStatus)
    }

    @Test
    fun truncatedStreamFailsInsteadOfSucceedingSilently() = runTest {
        val truncated = RECORDED_STREAM.takeWhile { it != '4' }
        assertThrows<ChatError> {
            ProviderTestSupport.collect(transport(MockHttpClient(MockHttpResponse(text = truncated))).stream(ChatRequest("m", emptyList())))
        }
    }

    @Test
    fun malformedAndUnknownEventsAreIgnored() {
        val parser = AnthropicStreamParser()
        val hostile = listOf(
            SseEvent(data = "{not json"),
            SseEvent(data = "[]"),
            SseEvent(data = """{"type":"content_block_delta","index":99,"delta":{"type":"text_delta","text":"orphan"}}"""),
            SseEvent(data = """{"type":"content_block_start","index":"zero"}"""),
            SseEvent(data = """{"type":"content_block_stop","index":5}"""),
            SseEvent(data = """{"type":"something_new"}"""),
        )
        for (event in hostile) assertTrue(parser.consume(event).isEmpty(), event.data)
    }

    @Test
    fun emptyToolInputCompletesWithEmptyObject() {
        val parser = AnthropicStreamParser()
        parser.consume(SseEvent(data = """{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_9","name":"now","input":{}}}"""))
        val events = parser.consume(SseEvent(data = """{"type":"content_block_stop","index":0}"""))
        assertEquals(
            listOf(ChatStreamEvent.ToolCallCompleted(ToolCallItem(id = "toolu_9", callId = "toolu_9", name = "now", argumentsJson = "{}"))),
            events,
        )
    }

    @Test
    fun redactedThinkingRoundTripsAsRedactedBlock() {
        val parser = AnthropicStreamParser()
        parser.consume(SseEvent(data = """{"type":"message_start","message":{"id":"msg_r","model":"m"}}"""))
        parser.consume(SseEvent(data = """{"type":"content_block_start","index":0,"content_block":{"type":"redacted_thinking","data":"opaque"}}"""))
        val item = parser.consume(SseEvent(data = """{"type":"content_block_stop","index":0}"""))
            .filterIsInstance<ChatStreamEvent.ReasoningCompleted>().single().item
        val body = AnthropicMessagesTransport.requestBody(
            ChatRequest("m", listOf(MessageItem(role = MessageRole.User, text = "Hi"), item)),
            maxTokens = 100,
        )
        val block = body["messages"]?.get(1)?.get("content")?.get(0)
        assertEquals("redacted_thinking", block?.get("type")?.stringValue)
        assertEquals("opaque", block?.get("data")?.stringValue)
    }

    private companion object {
        val RECORDED_STREAM = """
            event: message_start
            data: {"type":"message_start","message":{"id":"msg_01","type":"message","role":"assistant","model":"claude-test","content":[],"usage":{"input_tokens":42,"cache_read_input_tokens":10,"output_tokens":1}}}

            event: ping
            data: {"type":"ping"}

            event: content_block_start
            data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"The user wants the weather. "}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"I should call the tool."}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig-abc"}}

            event: content_block_stop
            data: {"type":"content_block_stop","index":0}

            event: content_block_start
            data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Checking the weather in Zürich "}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"for you."}}

            event: content_block_stop
            data: {"type":"content_block_stop","index":1}

            event: content_block_start
            data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_01","name":"get_weather","input":{}}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":""}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"city\": \"Zü"}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"rich\"}"}}

            event: content_block_stop
            data: {"type":"content_block_stop","index":2}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":87}}

            event: message_stop
            data: {"type":"message_stop"}

        """.trimIndent() + "\n"
    }
}
