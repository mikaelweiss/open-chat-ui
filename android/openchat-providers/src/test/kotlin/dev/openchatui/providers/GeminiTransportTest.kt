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
import dev.openchatui.models.get
import dev.openchatui.models.intValue
import dev.openchatui.models.parseJsonValue
import dev.openchatui.models.stringValue
import dev.openchatui.transports.ChatAuth
import dev.openchatui.transports.ChatRequest
import dev.openchatui.transports.MockHttpClient
import dev.openchatui.transports.MockHttpResponse
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class GeminiTransportTest {
    @Test
    fun requestBodyMapsRolesToolsAndSignatures() {
        val photo = ChatAttachment(kind = ChatAttachment.Kind.Image, filename = "p.jpg", mimeType = "image/jpeg", data = byteArrayOf(9, 9))
        val schema = JsonSchemaValue.Object(
            properties = mapOf(
                "city" to JsonSchemaValue.String("City"),
                "strict" to JsonSchemaValue.Boolean(),
                "filters" to JsonSchemaValue.Object(mapOf("open" to JsonSchemaValue.Boolean())),
            ),
            required = listOf("city"),
        )
        val request = ChatRequest(
            model = "gemini-2.5-flash",
            items = listOf(
                MessageItem(role = MessageRole.Developer, text = "Use metric units."),
                MessageItem(role = MessageRole.User, parts = listOf(MessagePart.Text("Weather?"), MessagePart.Image(photo))),
                ReasoningItem(summary = listOf("Need a tool."), encryptedContent = "sig-g"),
                ToolCallItem(callId = "c1", name = "get_weather", argumentsJson = """{"city":"Kyoto"}"""),
                ToolResultItem(callId = "c1", name = "get_weather", output = """{"temp":21}"""),
                MessageItem(role = MessageRole.Assistant, text = "It is 21 degrees."),
            ),
            instructions = "Be concise.",
            tools = listOf(ChatToolDefinition(name = "get_weather", description = "Weather", parameters = schema, strict = true)),
            reasoningEffort = ReasoningEffort.Medium,
            maxOutputTokens = 2_000,
        )
        val body = GeminiTransport.requestBody(request)

        assertEquals("Be concise.\n\nUse metric units.", body["systemInstruction"]?.get("parts")?.get(0)?.get("text")?.stringValue)

        val contents = body["contents"]!!.arrayValue!!
        assertEquals(listOf("user", "model", "user", "model"), contents.map { it["role"]?.stringValue })
        assertEquals("image/jpeg", contents[0]["parts"]?.get(1)?.get("inlineData")?.get("mimeType")?.stringValue)
        assertEquals("Kyoto", contents[1]["parts"]?.get(0)?.get("functionCall")?.get("args")?.get("city")?.stringValue)
        assertEquals("sig-g", contents[1]["parts"]?.get(0)?.get("thoughtSignature")?.stringValue)
        assertEquals("get_weather", contents[2]["parts"]?.get(0)?.get("functionResponse")?.get("name")?.stringValue)
        assertEquals("""{"temp":21}""", contents[2]["parts"]?.get(0)?.get("functionResponse")?.get("response")?.get("content")?.stringValue)
        assertNull(contents[3]["parts"]?.get(0)?.get("thoughtSignature"))

        val parameters = body["tools"]?.get(0)?.get("functionDeclarations")?.get(0)?.get("parameters")!!
        assertNull(parameters["additionalProperties"])
        assertNull(parameters["properties"]?.get("filters")?.get("additionalProperties"))
        assertEquals("boolean", parameters["properties"]?.get("strict")?.get("type")?.stringValue)
        assertEquals(parseJsonValue("""["city"]"""), parameters["required"])

        assertEquals(8_192, body["generationConfig"]?.get("thinkingConfig")?.get("thinkingBudget")?.intValue)
        assertEquals(true, body["generationConfig"]?.get("thinkingConfig")?.get("includeThoughts")?.boolValue)
        assertEquals(2_000, body["generationConfig"]?.get("maxOutputTokens")?.intValue)
    }

    @Test
    fun serverSideToolCallsAndOutputsAreNotReplayed() {
        val request = ChatRequest(
            model = "m",
            items = listOf(
                MessageItem(role = MessageRole.User, text = "Search"),
                ToolCallItem(id = "ws_1", callId = "ws_1", name = "web_search", argumentsJson = "{}", origin = ToolOrigin.Server),
                ToolResultItem(callId = "ws_1", name = "web_search", output = "hits"),
                MessageItem(role = MessageRole.Assistant, text = "Found it."),
            ),
        )
        val contents = GeminiTransport.requestBody(request)["contents"]!!.arrayValue!!
        assertEquals(listOf("user", "model"), contents.map { it["role"]?.stringValue })
        val parts = contents.flatMap { it["parts"]!!.arrayValue!! }
        assertTrue(parts.none { it["functionCall"] != null || it["functionResponse"] != null })
    }

    @Test
    fun reasoningOffSendsZeroBudget() {
        val body = GeminiTransport.requestBody(ChatRequest("gemini-2.5-flash", emptyList(), reasoningEffort = ReasoningEffort.None))
        assertEquals(0, body["generationConfig"]?.get("thinkingConfig")?.get("thinkingBudget")?.intValue)
        assertNull(GeminiTransport.requestBody(ChatRequest("gemini-2.5-flash", emptyList()))["generationConfig"])
    }

    @Test
    fun laterModelsTakeANamedThinkingLevel() {
        fun level(effort: ReasoningEffort): String? {
            val body = GeminiTransport.requestBody(ChatRequest("models/gemini-3-pro", emptyList(), reasoningEffort = effort))
            return body["generationConfig"]?.get("thinkingConfig")?.get("thinkingLevel")?.stringValue
        }
        assertEquals("minimal", level(ReasoningEffort.None))
        assertEquals("medium", level(ReasoningEffort.Medium))
        assertEquals("xhigh", level(ReasoningEffort.Max))
    }

    @Test
    fun streamingRequestTargetsSseEndpointWithGoogleKeyHeader() = runTest {
        val client = MockHttpClient(MockHttpResponse(text = RECORDED_STREAM))
        val transport = GeminiTransport(ChatAuth.ApiKey("g-key"), httpClient = client)
        ProviderTestSupport.collect(transport.stream(ChatRequest("models/gemini-test", listOf(MessageItem(role = MessageRole.User, text = "Hi")))))
        val sent = client.requests.single()
        assertEquals("https://generativelanguage.googleapis.com/v1beta/models/gemini-test:streamGenerateContent?alt=sse", sent.url)
        assertEquals("g-key", sent.header("x-goog-api-key"))
        assertNull(sent.header("Authorization"))
    }

    @Test
    fun nonStreamingRequestParsesSingleBody() = runTest {
        val json = """{"candidates":[{"content":{"role":"model","parts":[{"text":"Hello there."}]},"finishReason":"MAX_TOKENS"}],"responseId":"r2"}"""
        val client = MockHttpClient(MockHttpResponse(text = json))
        val transport = GeminiTransport(ChatAuth.ApiKey("g-key"), streaming = false, httpClient = client)
        val events = ProviderTestSupport.collect(transport.stream(ChatRequest("gemini-test", emptyList())))
        assertEquals("https://generativelanguage.googleapis.com/v1beta/models/gemini-test:generateContent", client.requests.single().url)
        assertTrue(events.contains(ChatStreamEvent.TextDelta("r2_text", "Hello there.")))
        assertEquals(ChatStreamEvent.Completed("r2", FinishReason.Length), events.last())
    }

    @Test
    fun parsesThoughtsFunctionCallsAndUsage() = runTest {
        val client = MockHttpClient(MockHttpResponse(text = RECORDED_STREAM))
        val events = ProviderTestSupport.collect(GeminiTransport(ChatAuth.ApiKey("k"), httpClient = client).stream(ChatRequest("gemini-test", emptyList())))

        assertEquals(ChatStreamEvent.ResponseStarted("resp_g1", "gemini-test"), events.first())
        assertTrue(events.contains(ChatStreamEvent.ReasoningSummaryDelta("resp_g1_reasoning_0", "Looking up the forecast.")))

        val reasoningIndex = events.indexOfFirst { it is ChatStreamEvent.ReasoningCompleted }
        val callIndex = events.indexOfFirst { it is ChatStreamEvent.ToolCallCompleted }
        assertTrue(reasoningIndex in 0 until callIndex, "Reasoning must precede the call so its signature replays on the right part")
        val reasoning = (events[reasoningIndex] as ChatStreamEvent.ReasoningCompleted).item
        assertEquals("sig-g", reasoning.encryptedContent)
        assertEquals("Looking up the forecast.", reasoning.summaryText)
        val call = (events[callIndex] as ChatStreamEvent.ToolCallCompleted).item
        assertEquals("get_weather", call.name)
        assertEquals("Kyoto", call.arguments?.get("city")?.stringValue)
        assertEquals("resp_g1_call_0", call.callId)
        assertEquals(ToolOrigin.Client, call.origin)

        assertTrue(events.contains(ChatStreamEvent.Usage(TokenUsage(inputTokens = 20, outputTokens = 20, reasoningTokens = 12, cachedInputTokens = 4))))
        assertEquals(ChatStreamEvent.Completed("resp_g1", FinishReason.ToolCalls), events.last())
    }

    @Test
    fun blockedPromptIsContentFiltered() {
        val error = assertThrows<ChatError> {
            GeminiResponseParser().consume(parseJsonValue("""{"promptFeedback":{"blockReason":"SAFETY"}}""")!!)
        }
        assertEquals(ChatError.Kind.ContentFiltered, error.kind)
    }

    @Test
    fun emptyStreamFailsInsteadOfSucceedingSilently() = runTest {
        val transport = GeminiTransport(ChatAuth.ApiKey("k"), httpClient = MockHttpClient(MockHttpResponse(text = ": keep-alive\n\n")))
        assertThrows<ChatError> { ProviderTestSupport.collect(transport.stream(ChatRequest("m", emptyList()))) }
    }

    private companion object {
        val RECORDED_STREAM = """
            data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Looking up the forecast.","thought":true}]}}],"responseId":"resp_g1","modelVersion":"gemini-test"}

            data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"get_weather","args":{"city":"Kyoto"}},"thoughtSignature":"sig-g"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":20,"candidatesTokenCount":8,"thoughtsTokenCount":12,"cachedContentTokenCount":4},"responseId":"resp_g1"}

        """.trimIndent() + "\n"
    }
}
