package dev.openchatui.cards

import dev.openchatui.models.ChatTheme
import dev.openchatui.models.JsonValue
import dev.openchatui.models.MeasurementSystem
import dev.openchatui.models.MessageDraftPayload
import dev.openchatui.models.QuizPayload
import dev.openchatui.models.RecipeIngredient
import dev.openchatui.models.RecipePayload
import dev.openchatui.models.RecipeScaler
import dev.openchatui.models.RgbaColor
import dev.openchatui.models.SportsPayload
import dev.openchatui.models.WeatherPayload
import dev.openchatui.models.boolValue
import dev.openchatui.models.get
import dev.openchatui.models.intValue
import dev.openchatui.models.objectValue
import java.net.URI
import java.net.URISyntaxException
import java.time.Duration
import java.time.Instant
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

// Pure logic behind the card views, kept free of Compose so it can be tested directly.

/** Small text helpers shared by the cards. */
public object CardText {
    /** "1 step", "3 steps". */
    public fun count(value: Int, singular: String, plural: String): String = "$value ${if (value == 1) singular else plural}"

    private fun host(url: String): String? = try {
        URI(url.trim()).host?.takeIf { it.isNotEmpty() }
    } catch (_: URISyntaxException) {
        null
    }

    /** Host name without a leading `www.`, or the full URL when there is no host. */
    public fun domain(url: String): String {
        val host = host(url) ?: return url
        return host.removePrefix("www.")
    }

    public fun isWebUrl(url: String): Boolean {
        val scheme = url.trim().substringBefore(':', "").lowercase()
        return (scheme == "https" || scheme == "http") && host(url) != null
    }

    /** Site icon location for a domain, used as a small badge on link previews. */
    public fun faviconUrl(url: String): String? {
        if (!isWebUrl(url)) return null
        return "https://${host(url)}/favicon.ico"
    }
}

// Recipes

public object RecipeText {
    /** "Serves 4 · 3 steps". */
    public fun servingsAndSteps(recipe: RecipePayload): String =
        "Serves ${recipe.servings} · " + CardText.count(recipe.steps.size, "step", "steps")

    /** "6 ingredients". */
    public fun ingredientCount(recipe: RecipePayload): String = CardText.count(recipe.ingredients.size, "ingredient", "ingredients")

    /** The first few ingredient names, for the summary row on the card. */
    public fun ingredientPreview(recipe: RecipePayload, limit: Int = 4): String {
        var text = recipe.ingredients.take(limit).joinToString(", ") { it.name }
        if (recipe.ingredients.size > limit) text += ", and more"
        return text
    }

    /** Quantity and unit column, for example "1 1/2 cup". Empty for "to taste" ingredients. */
    public fun quantityText(ingredient: RecipeIngredient): String {
        val quantity = ingredient.quantity ?: return ""
        var text = RecipeScaler.formatQuantity(quantity, ingredient.unit)
        ingredient.unit?.let { text += " " + it.abbreviation }
        return text
    }

    /** Ingredient name with its note, for example "garlic cloves (thinly sliced)". */
    public fun nameText(ingredient: RecipeIngredient): String {
        val note = ingredient.note
        return if (note.isNullOrEmpty()) ingredient.name else "${ingredient.name} ($note)"
    }

    /** The measurement system most of the recipe's units already use. Ties go to US. */
    public fun preferredSystem(recipe: RecipePayload): MeasurementSystem {
        val units = recipe.ingredients.mapNotNull { it.unit }
        val metric = units.count { it.system == MeasurementSystem.Metric }
        return if (metric > units.size - metric) MeasurementSystem.Metric else MeasurementSystem.Us
    }

    /** Plain-text copy of the recipe as currently scaled and converted. */
    public fun plainText(recipe: RecipePayload): String {
        val lines = mutableListOf(recipe.title, "Serves ${recipe.servings}", "", "Ingredients")
        lines += recipe.ingredients.map { "- " + RecipeScaler.displayText(it) }
        lines += listOf("", "Steps")
        lines += recipe.steps.mapIndexed { index, step -> "${index + 1}. ${step.text}" }
        val summary = recipe.summary
        if (!summary.isNullOrEmpty()) lines += listOf("", "Notes", summary)
        return lines.joinToString("\n")
    }
}

/** A pausable countdown measured against wall-clock instants, so it stays correct while the view redraws. */
public data class CountdownTimer(
    /** Length in seconds. */
    val duration: Double,
    val elapsedBeforeStart: Double = 0.0,
    val startedAt: Instant? = null,
) {
    /** [duration] with negative or non-finite lengths treated as zero. */
    private val limit: Double
        get() = if (duration.isFinite()) maxOf(0.0, duration) else 0.0

    public val isRunning: Boolean
        get() = startedAt != null

    /** Whether the timer has been started or has time on it. */
    public val hasProgress: Boolean
        get() = startedAt != null || elapsedBeforeStart > 0

    public fun elapsed(at: Instant): Double {
        val running = startedAt?.let { maxOf(0.0, seconds(it, at)) } ?: 0.0
        return minOf(limit, elapsedBeforeStart + running)
    }

    public fun remaining(at: Instant): Double = maxOf(0.0, limit - elapsed(at))

    public fun isFinished(at: Instant): Boolean = remaining(at) <= 0

    public fun start(at: Instant): CountdownTimer =
        if (startedAt != null || isFinished(at)) this else copy(startedAt = at)

    public fun pause(at: Instant): CountdownTimer =
        if (startedAt == null) this else copy(elapsedBeforeStart = elapsed(at), startedAt = null)

    public fun reset(): CountdownTimer = copy(elapsedBeforeStart = 0.0, startedAt = null)

    private companion object {
        private fun seconds(from: Instant, to: Instant): Double = Duration.between(from, to).toNanos() / 1_000_000_000.0
    }
}

public object CountdownFormatter {
    /** "9:59" or "1:02:03". Partial seconds round up so the display reaches "0:00" only when done. */
    public fun string(seconds: Double): String {
        val total = if (seconds.isFinite()) maxOf(0, ceil(seconds).toInt()) else 0
        val hours = total / 3_600
        val minutes = (total % 3_600) / 60
        val secs = total % 60
        return if (hours > 0) {
            String.format(Locale.ROOT, "%d:%02d:%02d", hours, minutes, secs)
        } else {
            String.format(Locale.ROOT, "%d:%02d", minutes, secs)
        }
    }
}

// Quizzes

/** Answers, position, and results for the Quiz side of a quiz card. Immutable; each action returns a new value. */
public data class QuizProgress(
    val questions: List<QuizPayload.Question>,
    val selections: Map<String, Int> = emptyMap(),
    val currentIndex: Int = 0,
    val revealedHints: Set<String> = emptySet(),
    val isShowingResults: Boolean = false,
) {
    public val jsonValue: JsonValue
        get() = JsonObject(
            mapOf(
                "selections" to JsonObject(selections.mapValues { JsonPrimitive(it.value) }),
                "index" to JsonPrimitive(currentIndex),
                "results" to JsonPrimitive(isShowingResults),
            ),
        )

    public val current: QuizPayload.Question?
        get() = questions.getOrNull(currentIndex)

    public val isLast: Boolean
        get() = currentIndex >= questions.size - 1

    /** "Question 1 of 3". */
    public val positionText: String
        get() = "Question ${currentIndex + 1} of ${questions.size}"

    public fun selection(question: QuizPayload.Question): Int? = selections[question.id]

    public val isCurrentAnswered: Boolean
        get() = current?.let { selections[it.id] != null } ?: false

    /** The first answer counts. Later taps on the same question are ignored. */
    public fun select(choice: Int): QuizProgress {
        val question = current ?: return this
        if (selections[question.id] != null || choice !in question.choices.indices) return this
        return copy(selections = selections + (question.id to choice))
    }

    public fun revealHint(): QuizProgress {
        val question = current ?: return this
        if (question.hint == null) return this
        return copy(revealedHints = revealedHints + question.id)
    }

    public fun isHintRevealed(question: QuizPayload.Question): Boolean = question.id in revealedHints

    public fun goNext(): QuizProgress = if (!isCurrentAnswered || isLast) this else copy(currentIndex = currentIndex + 1)

    public fun showResults(): QuizProgress = if (!isLast || !isCurrentAnswered) this else copy(isShowingResults = true)

    public fun reset(): QuizProgress = QuizProgress(questions)

    public val answeredCount: Int
        get() = questions.count { selections[it.id] != null }

    public val correctCount: Int
        get() = questions.count { question -> selections[question.id]?.let(question::isCorrect) == true }

    public val incorrectCount: Int
        get() = answeredCount - correctCount

    /** Whole-number percent of all questions answered correctly. */
    public val percentCorrect: Int
        get() = if (questions.isEmpty()) 0 else floor(correctCount.toDouble() / questions.size * 100 + 0.5).toInt()

    public companion object {
        /** Restores saved progress, dropping answers that no longer match a question. */
        public fun restore(questions: List<QuizPayload.Question>, state: JsonValue?): QuizProgress {
            val fresh = QuizProgress(questions)
            if (state == null) return fresh
            val selections = mutableMapOf<String, Int>()
            state["selections"]?.objectValue?.let { saved ->
                for (question in questions) {
                    val choice = saved[question.id]?.intValue
                    if (choice != null && choice in question.choices.indices) selections[question.id] = choice
                }
            }
            var index = 0
            val savedIndex = state["index"]?.intValue
            if (savedIndex != null && questions.isNotEmpty()) index = savedIndex.coerceIn(0, questions.size - 1)
            val restored = fresh.copy(selections = selections, currentIndex = index)
            val showResults = state["results"]?.boolValue == true && restored.answeredCount == questions.size && questions.isNotEmpty()
            return restored.copy(isShowingResults = showResults)
        }
    }
}

/** Position in a step walkthrough or flashcard deck, always within bounds. */
public class StepNavigator(count: Int, index: Int = 0) {
    public val count: Int = maxOf(0, count)
    public val index: Int = if (this.count == 0) 0 else index.coerceIn(0, this.count - 1)

    public val canGoBack: Boolean
        get() = index > 0

    public val canGoNext: Boolean
        get() = index < count - 1

    public fun back(): StepNavigator = select(index - 1)

    public fun next(): StepNavigator = select(index + 1)

    public fun select(newIndex: Int): StepNavigator = StepNavigator(count, newIndex)

    /** "Step 2 of 5". */
    public val positionText: String
        get() = "Step ${index + 1} of $count"

    override fun equals(other: Any?): Boolean = other is StepNavigator && count == other.count && index == other.index

    override fun hashCode(): Int = 31 * count + index

    override fun toString(): String = "StepNavigator($index of $count)"
}

// Weather

/** Sky style for the weather card, chosen from the condition's symbol name. */
public enum class WeatherSky {
    Clear,
    PartlyCloudy,
    Cloudy,
    Rain,
    Snow,
    Storm,
    Fog,
    Night;

    /**
     * Sky tint for each condition. The card blends it into the theme's own colors, so host themes
     * still set the overall tone; this palette only shifts the hue toward the weather.
     */
    public val tint: RgbaColor
        get() = when (this) {
            Clear -> RgbaColor.hex("#4A8FD9")
            PartlyCloudy -> RgbaColor.hex("#5F86B0")
            Cloudy -> RgbaColor.hex("#76838F")
            Rain -> RgbaColor.hex("#4B5B70")
            Snow -> RgbaColor.hex("#9FB1C4")
            Storm -> RgbaColor.hex("#3B3F57")
            Fog -> RgbaColor.hex("#858B92")
            Night -> RgbaColor.hex("#26345A")
        }

    public data class Gradient(val top: RgbaColor, val bottom: RgbaColor)

    /** Top and bottom gradient stops for a theme. */
    public fun gradient(theme: ChatTheme): Gradient =
        Gradient(top = theme.colors.userBubble.mixed(tint, 0.7), bottom = theme.colors.surface.mixed(tint, 0.3))

    public companion object {
        public fun from(symbolName: String): WeatherSky {
            val name = symbolName.lowercase()
            return when {
                "bolt" in name -> Storm
                "snow" in name || "sleet" in name || "hail" in name -> Snow
                "rain" in name || "drizzle" in name -> Rain
                "fog" in name || "haze" in name || "smoke" in name -> Fog
                "moon" in name -> Night
                "cloud.sun" in name -> PartlyCloudy
                "cloud" in name -> Cloudy
                "sun" in name -> Clear
                else -> Cloudy
            }
        }
    }
}

public object WeatherText {
    /** "18°". */
    public fun temperature(value: Double): String {
        if (!value.isFinite()) return "--"
        val rounded = if (value >= 0) floor(value + 0.5) else -floor(-value + 0.5)
        return "${rounded.toInt()}°"
    }

    /** "H:20°  L:13°", or `null` when either is missing. */
    public fun highLow(current: WeatherPayload.Current): String? {
        val high = current.high ?: return null
        val low = current.low ?: return null
        return "H:${temperature(high)}  L:${temperature(low)}"
    }
}

// Sports

public object SportsText {
    public enum class Side { Home, Away }

    /**
     * Status line for games that don't need a date, for example "Live · 3rd quarter" or "Final".
     * Returns `null` for scheduled games so the view can format the start time.
     */
    public fun status(game: SportsPayload.Game): String? = when (game.status) {
        SportsPayload.Game.Status.Live -> game.detail?.takeIf { it.isNotEmpty() }?.let { "Live · $it" } ?: "Live"
        SportsPayload.Game.Status.Final -> game.detail?.takeIf { it.isNotEmpty() } ?: "Final"
        SportsPayload.Game.Status.Postponed -> "Postponed"
        SportsPayload.Game.Status.Scheduled -> if (game.startDate == null) game.detail ?: "Scheduled" else null
    }

    /** The winning side of a finished game, or `null` for ties, unfinished games, or missing scores. */
    public fun winner(game: SportsPayload.Game): Side? {
        if (game.status != SportsPayload.Game.Status.Final) return null
        val home = game.homeScore ?: return null
        val away = game.awayScore ?: return null
        if (home == away) return null
        return if (home > away) Side.Home else Side.Away
    }

    public fun shortName(team: SportsPayload.Team): String = team.abbreviation?.takeIf { it.isNotEmpty() } ?: team.name

    /** "LKL at HCH". */
    public fun matchup(game: SportsPayload.Game): String = "${shortName(game.away)} at ${shortName(game.home)}"
}

// Products

public object RatingStars {
    public enum class Star { Filled, Half, Empty }

    /** Stars for a rating, rounded to the nearest half star. */
    public fun stars(rating: Double, maximum: Int = 5): List<Star> {
        val clamped = if (rating.isFinite()) rating.coerceIn(0.0, maxOf(maximum, 0).toDouble()) else 0.0
        val halves = floor(clamped * 2 + 0.5).toInt()
        return (0 until maxOf(maximum, 0)).map { index ->
            val filledHalves = halves - index * 2
            when {
                filledHalves >= 2 -> Star.Filled
                filledHalves == 1 -> Star.Half
                else -> Star.Empty
            }
        }
    }

    /** "4.6 out of 5, 1,820 reviews" for TalkBack. */
    public fun accessibilityText(rating: Double, reviewCount: Int?): String {
        var text = String.format(Locale.US, "%.1f out of 5", rating)
        if (reviewCount != null) {
            text += ", " + String.format(Locale.US, "%,d %s", reviewCount, if (reviewCount == 1) "review" else "reviews")
        }
        return text
    }
}

// Message drafts

public object MessageDraftText {
    public fun channelTitle(channel: MessageDraftPayload.Channel): String =
        if (channel == MessageDraftPayload.Channel.Email) "Email" else "Text"

    public fun sendTitle(channel: MessageDraftPayload.Channel): String =
        if (channel == MessageDraftPayload.Channel.Email) "Send email" else "Send text"

    /** Text placed on the clipboard or in the share sheet: subject line (email only) and body. */
    public fun shareText(draft: MessageDraftPayload): String {
        val subject = draft.subject
        if (draft.channel != MessageDraftPayload.Channel.Email || subject.isNullOrEmpty()) return draft.body
        return "Subject: $subject\n\n${draft.body}"
    }

    /**
     * A `mailto:` or `sms:` URI that opens the system composer with the draft filled in. Recipients
     * are joined with commas; the body and subject are percent-encoded.
     */
    public fun composeUri(draft: MessageDraftPayload): String {
        fun encode(text: String) = java.net.URLEncoder.encode(text, Charsets.UTF_8.name()).replace("+", "%20")
        val recipients = draft.recipients.map { it.trim() }.filter { it.isNotEmpty() }
        return when (draft.channel) {
            MessageDraftPayload.Channel.Email -> {
                val query = mutableListOf<String>()
                draft.subject?.takeIf { it.isNotBlank() }?.let { query.add("subject=${encode(it)}") }
                query.add("body=${encode(draft.body)}")
                "mailto:${recipients.joinToString(",") { encode(it).replace("%40", "@") }}?${query.joinToString("&")}"
            }
            MessageDraftPayload.Channel.TextMessage ->
                "smsto:${recipients.joinToString(",") { encode(it).replace("%2B", "+") }}?body=${encode(draft.body)}"
        }
    }
}
