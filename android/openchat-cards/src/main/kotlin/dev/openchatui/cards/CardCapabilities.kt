package dev.openchatui.cards

import dev.openchatui.core.CapabilityContext
import dev.openchatui.core.CapabilityResult
import dev.openchatui.core.ChatCapability
import dev.openchatui.core.SportsDataProvider
import dev.openchatui.core.SportsQuery
import dev.openchatui.core.ToolArguments
import dev.openchatui.core.WeatherDataProvider
import dev.openchatui.core.WeatherQuery
import dev.openchatui.core.card
import dev.openchatui.core.failure
import dev.openchatui.core.json
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.ArtifactItem
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.ChatToolDefinition
import dev.openchatui.models.ImageCarouselPayload
import dev.openchatui.models.JsonSchemaValue
import dev.openchatui.models.JsonValue
import dev.openchatui.models.LinkPreviewPayload
import dev.openchatui.models.MessageDraftPayload
import dev.openchatui.models.OpenChatLog
import dev.openchatui.models.PayloadCoding
import dev.openchatui.models.ProductCardPayload
import dev.openchatui.models.QuizPayload
import dev.openchatui.models.RecipePayload
import dev.openchatui.models.RecipeUnit
import dev.openchatui.models.SportsPayload
import dev.openchatui.models.StepCardPayload
import dev.openchatui.models.TemperatureUnit
import dev.openchatui.models.TranslationPayload
import dev.openchatui.models.WeatherPayload
import dev.openchatui.models.arrayValue
import dev.openchatui.models.card
import dev.openchatui.models.get
import dev.openchatui.models.newItemId
import dev.openchatui.models.stringValue
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.serializer

/**
 * Normalizes model-written tool arguments before decoding them into L0 payloads.
 *
 * Models rarely send item IDs or empty arrays, but the payload types require them, so missing
 * values are filled in here instead of failing the whole card.
 */
internal object CardArguments {
    val log = OpenChatLog("Cards")

    private val emptyArray = JsonArray(emptyList())

    /** Sets [defaults] for keys that are missing or `null`. */
    fun withDefaults(value: JsonValue, defaults: Map<String, JsonValue>): JsonValue {
        if (value !is JsonObject) return value
        val updated = LinkedHashMap(value)
        for ((key, fallback) in defaults) {
            val existing = updated[key]
            if (existing == null || existing is JsonNull) updated[key] = fallback
        }
        return JsonObject(updated)
    }

    fun withEmptyArrays(value: JsonValue, vararg keys: String): JsonValue = withDefaults(value, keys.associateWith { emptyArray })

    /** Applies [transform] to every element of the array stored at [key]. */
    fun mapArray(value: JsonValue, key: String, transform: (JsonValue) -> JsonValue): JsonValue {
        if (value !is JsonObject) return value
        val items = value[key] as? JsonArray ?: return value
        return JsonObject(LinkedHashMap(value).apply { put(key, JsonArray(items.map(transform))) })
    }

    fun withId(value: JsonValue): JsonValue = withDefaults(value, mapOf("id" to JsonPrimitive(newItemId())))

    fun <T> decode(deserializer: DeserializationStrategy<T>, value: JsonValue): T? = try {
        PayloadCoding.decode(deserializer, value)
    } catch (error: SerializationException) {
        log.error("Card arguments for ${deserializer.descriptor.serialName} failed to decode: $error")
        null
    } catch (error: IllegalArgumentException) {
        log.error("Card arguments for ${deserializer.descriptor.serialName} failed to decode: $error")
        null
    }

    inline fun <reified T> decode(value: JsonValue): T? = decode(serializer<T>(), value)

    fun isNonEmpty(text: String?): Boolean = !text.isNullOrBlank()

    /**
     * Whether every string at `items[*].field` is one of [allowed]. Payload decoding turns unknown
     * enum values into defaults, so values a model made up are rejected here explicitly.
     */
    fun enumValuesAreKnown(value: JsonValue, arrayKey: String, field: String, allowed: Set<String>): Boolean {
        val items = value[arrayKey]?.arrayValue ?: return true
        return items.all { item ->
            val raw = item[field] ?: return@all true
            raw is JsonNull || raw.stringValue in allowed
        }
    }

    val webUrlSchema: JsonSchemaValue = JsonSchemaValue.String("An https URL.")
}

private fun tool(name: String, description: String, parameters: JsonSchemaValue): List<ChatToolDefinition> =
    listOf(ChatToolDefinition(name = name, description = description, parameters = parameters))

private fun obj(required: List<String>, description: String? = null, vararg properties: Pair<String, JsonSchemaValue>): JsonSchemaValue =
    JsonSchemaValue.Object(properties = linkedMapOf(*properties), required = required, description = description)

private fun str(description: String? = null, enumValues: List<String>? = null): JsonSchemaValue = JsonSchemaValue.String(description, enumValues)

private fun num(description: String? = null): JsonSchemaValue = JsonSchemaValue.Number(description)

private fun int(description: String? = null): JsonSchemaValue = JsonSchemaValue.Integer(description)

private fun arr(items: JsonSchemaValue, description: String? = null): JsonSchemaValue = JsonSchemaValue.Array(items, description)

// Images

public class ImageCarouselCapability : ChatCapability {
    override val id: String = CapabilityId.IMAGE_CAROUSEL
    override val displayName: String = "Images"
    override val systemImage: String = "photo.on.rectangle"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show a horizontal row of images the person can tap to view full screen.",
        obj(
            listOf("images"),
            null,
            "title" to str("Optional heading shown above the images."),
            "images" to arr(
                obj(
                    listOf("url"),
                    null,
                    "url" to str("Direct https URL of the image file."),
                    "caption" to str("Short caption."),
                    "altText" to str("What the image shows, read by screen readers."),
                    "sourceURL" to str("Page the image comes from."),
                ),
                "Images to show, in order.",
            ),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson)
            ?: return CapabilityResult.failure("The images were missing or not valid web addresses, so they couldn't be shown.")
        return CapabilityResult.card(
            id,
            payload.title ?: "Images",
            payload,
            summary = "Showed " + CardText.count(payload.images.size, "image", "images") + ".",
        )
    }

    public companion object {
        public const val TOOL_NAME: String = "show_images"

        internal fun payload(argumentsJson: String): ImageCarouselPayload? {
            val value = CardArguments.mapArray(ToolArguments(argumentsJson).value, "images", CardArguments::withId)
            val payload = CardArguments.decode<ImageCarouselPayload>(value) ?: return null
            val images = payload.images.filter { CardText.isWebUrl(it.url) }
            return if (images.isEmpty()) null else payload.copy(images = images)
        }
    }
}

// Weather

public class WeatherCapability(public val provider: WeatherDataProvider? = null) : ChatCapability {
    override val id: String = CapabilityId.WEATHER
    override val displayName: String = "Weather"
    override val systemImage: String = "cloud.sun"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition>
        get() = if (provider == null) {
            tool(TOOL_NAME, "Show a weather card with current conditions and an hourly forecast you provide.", payloadSchema)
        } else {
            tool(TOOL_NAME, "Look up and show current weather and the hourly forecast for a place.", querySchema)
        }

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val arguments = ToolArguments(argumentsJson)
        val location = arguments.string("location")
        if (provider != null && location != null) {
            val unit = when (arguments.string("unit")) {
                "celsius" -> TemperatureUnit.Celsius
                "fahrenheit" -> TemperatureUnit.Fahrenheit
                else -> if (context.locale.country in FAHRENHEIT_REGIONS) TemperatureUnit.Fahrenheit else TemperatureUnit.Celsius
            }
            return try {
                val payload = provider.weather(WeatherQuery(locationName = location, unit = unit))
                card(payload)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                CardArguments.log.error("Weather lookup failed: $error")
                CapabilityResult.failure("The weather couldn't be loaded right now. Try again later.")
            }
        }
        val payload = CardArguments.decode<WeatherPayload>(CardArguments.withEmptyArrays(arguments.value, "hourly", "daily"))
            ?: return CapabilityResult.failure(
                if (provider == null) "Weather details were missing, so the card couldn't be shown." else "Say which place to get the weather for.",
            )
        return card(payload)
    }

    private fun card(payload: WeatherPayload): CapabilityResult = CapabilityResult.card(
        id,
        "Weather in ${payload.locationName}",
        payload,
        summary = "${payload.current.condition}, ${WeatherText.temperature(payload.current.temperature)}",
    )

    public companion object {
        public const val TOOL_NAME: String = "show_weather"

        /** Regions that use Fahrenheit by default. */
        private val FAHRENHEIT_REGIONS = setOf("US", "LR", "MM", "BS", "BZ", "KY", "PW")

        private val unitSchema = str("Temperature unit.", listOf("celsius", "fahrenheit"))

        internal val querySchema: JsonSchemaValue = obj(
            listOf("location"),
            null,
            "location" to str("City or place name, for example \"Lisbon\"."),
            "unit" to unitSchema,
        )

        internal val payloadSchema: JsonSchemaValue = obj(
            listOf("locationName", "unit", "current"),
            null,
            "locationName" to str("Place name shown on the card."),
            "unit" to unitSchema,
            "current" to obj(
                listOf("temperature", "condition", "symbolName"),
                null,
                "temperature" to num("Current temperature."),
                "apparentTemperature" to num("Feels-like temperature."),
                "condition" to str("Plain condition, for example \"Partly cloudy\"."),
                "symbolName" to str("SF Symbol name, for example \"cloud.sun\"."),
                "high" to num("Today's high."),
                "low" to num("Today's low."),
                "humidity" to num("Relative humidity from 0 to 1."),
                "windSpeed" to num("Wind speed."),
            ),
            "hourly" to arr(
                obj(
                    listOf("date", "temperature", "symbolName"),
                    null,
                    "date" to str("ISO 8601 date-time."),
                    "temperature" to num(),
                    "symbolName" to str("SF Symbol name."),
                    "precipitationChance" to num("From 0 to 1."),
                ),
            ),
            "daily" to arr(
                obj(
                    listOf("date", "high", "low", "symbolName"),
                    null,
                    "date" to str("ISO 8601 date."),
                    "high" to num(),
                    "low" to num(),
                    "symbolName" to str("SF Symbol name."),
                    "precipitationChance" to num("From 0 to 1."),
                ),
            ),
            "attribution" to str("Data source credit."),
        )
    }
}

// Recipes

public class RecipeCapability : ChatCapability {
    override val id: String = CapabilityId.RECIPE
    override val displayName: String = "Recipes"
    override val systemImage: String = "fork.knife"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show a recipe card with scalable ingredients, US and metric units, and step timers.",
        obj(
            listOf("title", "servings", "ingredients", "steps"),
            null,
            "title" to str("Recipe name."),
            "summary" to str("One or two sentences about the dish, shown as Notes."),
            "servings" to int("Number of servings the quantities make."),
            "prepMinutes" to int("Prep time in minutes."),
            "cookMinutes" to int("Cook time in minutes."),
            "imageURL" to CardArguments.webUrlSchema,
            "ingredients" to arr(
                obj(
                    listOf("name"),
                    null,
                    "name" to str("Ingredient name, for example \"olive oil\"."),
                    "quantity" to num("Amount as a number. Leave out for \"to taste\"."),
                    "unit" to str("Unit. Leave out for counted items such as eggs.", UNIT_NAMES.toList()),
                    "note" to str("Preparation note, for example \"finely chopped\"."),
                ),
            ),
            "steps" to arr(
                obj(
                    listOf("text"),
                    null,
                    "text" to str("What to do in this step."),
                    "timerSeconds" to int("Optional timer length in seconds."),
                ),
            ),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson)
            ?: return CapabilityResult.failure("The recipe needs a title, servings, ingredients, and steps before it can be shown.")
        return CapabilityResult.card(id, payload.title, payload, summary = RecipeText.servingsAndSteps(payload))
    }

    public companion object {
        public const val TOOL_NAME: String = "show_recipe"

        /** Wire names of [RecipeUnit], in declaration order. */
        internal val UNIT_NAMES: Set<String> = RecipeUnit.entries.map { unit ->
            RecipeUnit.serializer().descriptor.getElementName(unit.ordinal)
        }.toCollection(LinkedHashSet())

        internal fun payload(argumentsJson: String): RecipePayload? {
            var value = ToolArguments(argumentsJson).value
            if (!CardArguments.enumValuesAreKnown(value, "ingredients", "unit", UNIT_NAMES)) return null
            value = CardArguments.mapArray(value, "ingredients", CardArguments::withId)
            value = CardArguments.mapArray(value, "steps", CardArguments::withId)
            val payload = CardArguments.decode<RecipePayload>(value) ?: return null
            if (payload.servings < 1 || payload.ingredients.isEmpty() || payload.steps.isEmpty()) return null
            return payload
        }
    }
}

// Quizzes

public class QuizCapability : ChatCapability {
    override val id: String = CapabilityId.QUIZ
    override val displayName: String = "Quizzes and flashcards"
    override val systemImage: String = "graduationcap"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show an interactive multiple-choice quiz, flashcards, or both.",
        obj(
            listOf("title"),
            null,
            "title" to str("Quiz title."),
            "defaultMode" to str("Which side opens first.", listOf("quiz", "flashcards")),
            "questions" to arr(
                obj(
                    listOf("prompt", "choices", "correctIndex"),
                    null,
                    "prompt" to str("The question."),
                    "choices" to arr(str(), "Two to five answer choices."),
                    "correctIndex" to int("Zero-based index of the correct choice."),
                    "hint" to str("Optional hint."),
                    "explanation" to str("Why the answer is correct."),
                ),
            ),
            "flashcards" to arr(
                obj(listOf("front", "back"), null, "front" to str("Term or question."), "back" to str("Definition or answer.")),
            ),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson)
            ?: return CapabilityResult.failure("The quiz needs questions with at least two choices and a valid correct answer, or flashcards.")
        val parts = mutableListOf<String>()
        if (payload.questions.isNotEmpty()) parts.add(CardText.count(payload.questions.size, "question", "questions"))
        if (payload.flashcards.isNotEmpty()) parts.add(CardText.count(payload.flashcards.size, "flashcard", "flashcards"))
        return CapabilityResult.card(id, payload.title, payload, summary = parts.joinToString(" and "))
    }

    public companion object {
        public const val TOOL_NAME: String = "show_quiz"

        internal fun payload(argumentsJson: String): QuizPayload? {
            val value = ToolArguments(argumentsJson).value
            val hasQuestions = !value["questions"]?.arrayValue.isNullOrEmpty()
            var normalized = CardArguments.withDefaults(
                value,
                mapOf(
                    "questions" to JsonArray(emptyList()),
                    "flashcards" to JsonArray(emptyList()),
                    "defaultMode" to JsonPrimitive(if (hasQuestions) "quiz" else "flashcards"),
                ),
            )
            normalized = CardArguments.mapArray(normalized, "questions", CardArguments::withId)
            normalized = CardArguments.mapArray(normalized, "flashcards", CardArguments::withId)
            var payload = CardArguments.decode<QuizPayload>(normalized) ?: return null
            val validQuestions = payload.questions.all { it.choices.size >= 2 && it.correctIndex in it.choices.indices }
            if (!validQuestions || (payload.questions.isEmpty() && payload.flashcards.isEmpty())) return null
            if (payload.questions.isEmpty()) payload = payload.copy(defaultMode = QuizPayload.Mode.Flashcards)
            if (payload.flashcards.isEmpty()) payload = payload.copy(defaultMode = QuizPayload.Mode.Quiz)
            return payload
        }
    }
}

// Step cards

public class StepCardsCapability : ChatCapability {
    override val id: String = CapabilityId.STEP_CARDS
    override val displayName: String = "Step-by-step guides"
    override val systemImage: String = "list.number"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show numbered steps the person can page through one at a time.",
        obj(
            listOf("title", "steps"),
            null,
            "title" to str("What the steps accomplish."),
            "steps" to arr(
                obj(
                    listOf("title", "detail"),
                    null,
                    "title" to str("Short step title."),
                    "detail" to str("What to do."),
                    "imageURL" to CardArguments.webUrlSchema,
                ),
            ),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson) ?: return CapabilityResult.failure("The guide needs a title and at least one step.")
        return CapabilityResult.card(id, payload.title, payload, summary = CardText.count(payload.steps.size, "step", "steps"))
    }

    public companion object {
        public const val TOOL_NAME: String = "show_steps"

        internal fun payload(argumentsJson: String): StepCardPayload? {
            val value = CardArguments.mapArray(ToolArguments(argumentsJson).value, "steps", CardArguments::withId)
            val payload = CardArguments.decode<StepCardPayload>(value) ?: return null
            return if (payload.steps.isEmpty()) null else payload
        }
    }
}

// Link previews

/** Tool arguments for `show_link_previews`. */
@Serializable
public data class LinkPreviewListPayload(val links: List<LinkPreviewPayload>)

public class LinkPreviewCapability : ChatCapability {
    override val id: String = CapabilityId.LINK_PREVIEW
    override val displayName: String = "Link previews"
    override val systemImage: String = "link"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show preview cards for web pages the person can open.",
        obj(
            listOf("links"),
            null,
            "links" to arr(
                obj(
                    listOf("url", "title"),
                    null,
                    "url" to str("Page URL (https)."),
                    "title" to str("Page title."),
                    "snippet" to str("One or two sentences about the page."),
                    "siteName" to str("Name of the website."),
                    "imageURL" to CardArguments.webUrlSchema,
                ),
                "Pages to preview, most relevant first.",
            ),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val links = links(argumentsJson)
        if (links.isEmpty()) return CapabilityResult.failure("The links were missing or not valid web addresses, so no previews were shown.")
        val artifacts = links.map { ArtifactItem.card(id, it.title, it) }
        val output = JsonObject(
            mapOf(
                "status" to JsonPrimitive("shown"),
                "count" to JsonPrimitive(links.size),
                "titles" to JsonArray(links.map { JsonPrimitive(it.title) }),
            ),
        )
        return CapabilityResult.json(output, artifacts)
    }

    public companion object {
        public const val TOOL_NAME: String = "show_link_previews"

        internal fun links(argumentsJson: String): List<LinkPreviewPayload> {
            val payload = CardArguments.decode<LinkPreviewListPayload>(ToolArguments(argumentsJson).value) ?: return emptyList()
            return payload.links.filter { CardText.isWebUrl(it.url) }
        }
    }
}

// Message drafts

public class MessageDraftCapability : ChatCapability {
    override val id: String = CapabilityId.MESSAGE_DRAFT
    override val displayName: String = "Message drafts"
    override val systemImage: String = "envelope"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show a ready-to-send email or text message draft. Nothing is sent until the person taps Send.",
        obj(
            listOf("channel", "body"),
            null,
            "channel" to str("Email or text message.", listOf("email", "textMessage")),
            "approach" to str("Short description of the tone or strategy."),
            "recipients" to arr(str(), "Email addresses or phone numbers, if known."),
            "subject" to str("Email subject line."),
            "body" to str("The full message."),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson) ?: return CapabilityResult.failure("The draft needs a channel and a message body.")
        val title = payload.subject?.takeIf(CardArguments::isNonEmpty) ?: (MessageDraftText.channelTitle(payload.channel) + " draft")
        return CapabilityResult.card(id, title, payload, summary = "The draft is shown. It hasn't been sent.")
    }

    public companion object {
        public const val TOOL_NAME: String = "draft_message"

        internal fun payload(argumentsJson: String): MessageDraftPayload? {
            val value = CardArguments.withEmptyArrays(ToolArguments(argumentsJson).value, "recipients")
            val payload = CardArguments.decode<MessageDraftPayload>(value) ?: return null
            return if (CardArguments.isNonEmpty(payload.body)) payload else null
        }
    }
}

// Translations

public class TranslationCapability : ChatCapability {
    override val id: String = CapabilityId.TRANSLATION
    override val displayName: String = "Translations"
    override val systemImage: String = "character.bubble"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show original and translated text side by side with Copy and Read Aloud.",
        obj(
            listOf("sourceText", "sourceLanguage", "translatedText", "targetLanguage"),
            null,
            "sourceText" to str("Original text."),
            "sourceLanguage" to str("Language name in English, for example \"English\"."),
            "translatedText" to str("Translated text."),
            "targetLanguage" to str("Language name in English, for example \"Portuguese\"."),
            "pronunciation" to str("Optional pronunciation guide."),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson)
            ?: return CapabilityResult.failure("The translation needs the original text, the translated text, and both languages.")
        return CapabilityResult.card(id, "Translation", payload, summary = "${payload.sourceLanguage} to ${payload.targetLanguage}")
    }

    public companion object {
        public const val TOOL_NAME: String = "show_translation"

        internal fun payload(argumentsJson: String): TranslationPayload? {
            val payload = CardArguments.decode<TranslationPayload>(ToolArguments(argumentsJson).value) ?: return null
            return if (CardArguments.isNonEmpty(payload.sourceText) && CardArguments.isNonEmpty(payload.translatedText)) payload else null
        }
    }
}

// Sports

public class SportsCapability(public val provider: SportsDataProvider? = null) : ChatCapability {
    override val id: String = CapabilityId.SPORTS
    override val displayName: String = "Sports"
    override val systemImage: String = "sportscourt"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition>
        get() = if (provider == null) {
            tool(TOOL_NAME, "Show a scoreboard, schedule, or standings card from results you provide.", payloadSchema)
        } else {
            tool(TOOL_NAME, "Look up and show scores, a schedule, or standings for a league or team.", querySchema)
        }

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val arguments = ToolArguments(argumentsJson)
        val hasResults = arguments.value["games"] != null || arguments.value["standings"] != null
        val league = arguments.string("league")
        if (provider != null && !hasResults && league != null) {
            val kind = SportsPayload.Kind.entries.firstOrNull { kindName(it) == arguments.string("kind") } ?: SportsPayload.Kind.Scoreboard
            return try {
                val payload = provider.sports(SportsQuery(kind = kind, league = league, team = arguments.string("team"), date = arguments.date("date")))
                CapabilityResult.card(id, payload.title ?: payload.league, payload, summary = summary(payload))
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                CardArguments.log.error("Sports lookup failed: $error")
                CapabilityResult.failure("Sports results couldn't be loaded right now. Try again later.")
            }
        }
        val payload = payload(arguments.value)
            ?: return CapabilityResult.failure("The sports card needs a league and at least one game or standing.")
        return CapabilityResult.card(id, payload.title ?: payload.league, payload, summary = summary(payload))
    }

    public companion object {
        public const val TOOL_NAME: String = "show_sports"

        private fun kindName(kind: SportsPayload.Kind): String = SportsPayload.Kind.serializer().descriptor.getElementName(kind.ordinal)

        private val kindSchema = str("Which layout to show.", listOf("scoreboard", "schedule", "standings"))

        private val teamSchema = obj(
            listOf("name"),
            null,
            "name" to str("Full team name."),
            "abbreviation" to str("Two to four letter abbreviation."),
            "logoURL" to CardArguments.webUrlSchema,
        )

        internal val querySchema: JsonSchemaValue = obj(
            listOf("kind", "league"),
            null,
            "kind" to kindSchema,
            "league" to str("League name, for example \"NBA\"."),
            "team" to str("Optional team to focus on."),
            "date" to str("Optional ISO 8601 date."),
        )

        internal val payloadSchema: JsonSchemaValue = obj(
            listOf("kind", "league"),
            null,
            "kind" to kindSchema,
            "league" to str("League name."),
            "title" to str("Card title."),
            "games" to arr(
                obj(
                    listOf("home", "away", "status"),
                    null,
                    "home" to teamSchema,
                    "away" to teamSchema,
                    "homeScore" to int(),
                    "awayScore" to int(),
                    "status" to str("Game status.", listOf("scheduled", "live", "final", "postponed")),
                    "detail" to str("For example \"3rd quarter\" or \"Final/OT\"."),
                    "startDate" to str("ISO 8601 date-time."),
                ),
            ),
            "standings" to arr(
                obj(
                    listOf("team", "rank", "wins", "losses"),
                    null,
                    "team" to teamSchema,
                    "rank" to int(),
                    "wins" to int(),
                    "losses" to int(),
                    "ties" to int(),
                ),
            ),
        )

        internal fun payload(value: JsonValue): SportsPayload? {
            var normalized = CardArguments.withEmptyArrays(value, "games", "standings")
            normalized = CardArguments.mapArray(normalized, "games", CardArguments::withId)
            val payload = CardArguments.decode<SportsPayload>(normalized) ?: return null
            return if (payload.games.isEmpty() && payload.standings.isEmpty()) null else payload
        }

        internal fun summary(payload: SportsPayload): String =
            if (payload.kind == SportsPayload.Kind.Standings) {
                CardText.count(payload.standings.size, "team", "teams")
            } else {
                CardText.count(payload.games.size, "game", "games")
            }
    }
}

// Products

public class ProductCardCapability : ChatCapability {
    override val id: String = CapabilityId.PRODUCT_CARD
    override val displayName: String = "Products"
    override val systemImage: String = "bag"
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override val tools: List<ChatToolDefinition> = tool(
        TOOL_NAME,
        "Show one product pick, a side-by-side comparison, or a carousel of products.",
        obj(
            listOf("products"),
            null,
            "layout" to str(
                "single for one pick, comparison for two or three side by side, carousel for more.",
                listOf("single", "comparison", "carousel"),
            ),
            "title" to str("Card title."),
            "products" to arr(
                obj(
                    listOf("name"),
                    null,
                    "name" to str("Product name."),
                    "brand" to str("Brand."),
                    "price" to str("Display price with currency, for example \"$129\"."),
                    "rating" to num("Average rating from 0 to 5."),
                    "reviewCount" to int("Number of reviews."),
                    "imageURL" to CardArguments.webUrlSchema,
                    "url" to CardArguments.webUrlSchema,
                    "highlights" to arr(str(), "Two to four short selling points."),
                ),
            ),
        ),
    )

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult {
        val payload = payload(argumentsJson) ?: return CapabilityResult.failure("The product card needs at least one product with a name.")
        val title = payload.title ?: if (payload.products.size == 1) payload.products[0].name else "Products"
        return CapabilityResult.card(id, title, payload, summary = CardText.count(payload.products.size, "product", "products"))
    }

    public companion object {
        public const val TOOL_NAME: String = "show_products"

        public fun defaultLayout(productCount: Int): ProductCardPayload.Layout = when {
            productCount <= 1 -> ProductCardPayload.Layout.Single
            productCount <= 3 -> ProductCardPayload.Layout.Comparison
            else -> ProductCardPayload.Layout.Carousel
        }

        private fun layoutName(layout: ProductCardPayload.Layout): String =
            ProductCardPayload.Layout.serializer().descriptor.getElementName(layout.ordinal)

        internal fun payload(argumentsJson: String): ProductCardPayload? {
            val value = ToolArguments(argumentsJson).value
            val count = value["products"]?.arrayValue?.size ?: 0
            var normalized = CardArguments.withDefaults(value, mapOf("layout" to JsonPrimitive(layoutName(defaultLayout(count)))))
            normalized = CardArguments.mapArray(normalized, "products") { product ->
                CardArguments.withEmptyArrays(CardArguments.withId(product), "highlights")
            }
            val payload = CardArguments.decode<ProductCardPayload>(normalized) ?: return null
            return if (payload.products.isEmpty()) null else payload
        }
    }
}

/** The standard card capabilities without any view registration, for headless use and tests. */
public object StandardCards {
    public fun capabilities(
        weatherProvider: WeatherDataProvider? = null,
        sportsProvider: SportsDataProvider? = null,
    ): List<ChatCapability> = listOf(
        ImageCarouselCapability(),
        WeatherCapability(weatherProvider),
        RecipeCapability(),
        QuizCapability(),
        StepCardsCapability(),
        LinkPreviewCapability(),
        MessageDraftCapability(),
        TranslationCapability(),
        SportsCapability(sportsProvider),
        ProductCardCapability(),
    )
}
