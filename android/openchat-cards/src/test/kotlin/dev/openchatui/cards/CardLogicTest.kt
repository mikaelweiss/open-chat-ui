package dev.openchatui.cards

import dev.openchatui.models.MeasurementSystem
import dev.openchatui.models.QuizPayload
import dev.openchatui.models.RecipeIngredient
import dev.openchatui.models.RecipePayload
import dev.openchatui.models.RecipeStep
import dev.openchatui.models.RecipeUnit
import dev.openchatui.models.WeatherPayload
import dev.openchatui.models.jsonObjectOf
import java.time.Instant
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.Arguments
import org.junit.jupiter.params.provider.MethodSource

@DisplayName("Card logic")
class CardLogicTest {
    @Test
    fun quizProgressGradesFirstAnswerOnly() {
        val questions = listOf(
            QuizPayload.Question(id = "a", prompt = "1", choices = listOf("x", "y"), correctIndex = 0),
            QuizPayload.Question(id = "b", prompt = "2", choices = listOf("x", "y", "z"), correctIndex = 2),
        )
        var progress = QuizProgress(questions)
        assertEquals("Question 1 of 2", progress.positionText)
        progress = progress.goNext()
        assertEquals(0, progress.currentIndex, "Can't skip an unanswered question")
        progress = progress.select(1).select(0)
        assertEquals(1, progress.selection(questions[0]), "The first answer counts")
        progress = progress.showResults()
        assertFalse(progress.isShowingResults, "Results only after the last question")
        progress = progress.goNext().select(5)
        assertFalse(progress.isCurrentAnswered, "Out-of-range choices are ignored")
        progress = progress.select(2).showResults()
        assertTrue(progress.isShowingResults)
        assertEquals(1, progress.correctCount)
        assertEquals(1, progress.incorrectCount)
        assertEquals(50, progress.percentCorrect)
        progress = progress.reset()
        assertTrue(progress.answeredCount == 0 && progress.currentIndex == 0 && !progress.isShowingResults)
    }

    @Test
    fun quizHintsRevealOnlyWhenPresent() {
        val withHint = QuizPayload.Question(id = "a", prompt = "1", choices = listOf("x", "y"), correctIndex = 0, hint = "Think")
        val withoutHint = withHint.copy(id = "b", hint = null)
        val progress = QuizProgress(listOf(withHint, withoutHint)).revealHint()
        assertTrue(progress.isHintRevealed(withHint))
        val second = progress.select(0).goNext().revealHint()
        assertFalse(second.isHintRevealed(withoutHint))
    }

    @Test
    fun quizProgressRestoresOnlyValidState() {
        val questions = listOf(QuizPayload.Question(id = "a", prompt = "1", choices = listOf("x", "y"), correctIndex = 0))
        val progress = QuizProgress(questions).select(0).showResults()
        assertEquals(progress, QuizProgress.restore(questions, progress.jsonValue))

        val hostile = jsonObjectOf(
            "selections" to jsonObjectOf("a" to JsonPrimitive(9), "zzz" to JsonPrimitive(0)),
            "index" to JsonPrimitive(40),
            "results" to JsonPrimitive(true),
        )
        val sanitized = QuizProgress.restore(questions, hostile)
        assertTrue(sanitized.selections.isEmpty())
        assertEquals(0, sanitized.currentIndex)
        assertFalse(sanitized.isShowingResults)
        assertEquals(QuizProgress(questions), QuizProgress.restore(questions, JsonPrimitive("garbage")))
    }

    @Test
    fun stepNavigatorClamps() {
        var navigator = StepNavigator(count = 3, index = 10)
        assertTrue(navigator.index == 2 && !navigator.canGoNext)
        navigator = navigator.next()
        assertEquals(2, navigator.index)
        navigator = navigator.select(-4)
        assertTrue(navigator.index == 0 && !navigator.canGoBack)
        assertEquals("Step 1 of 3", navigator.positionText)
        val empty = StepNavigator(count = 0).next()
        assertTrue(empty.index == 0 && !empty.canGoNext && !empty.canGoBack)
    }

    @ParameterizedTest
    @MethodSource("countdownCases")
    @DisplayName("Countdown text rounds partial seconds up")
    fun countdownText(seconds: Double, expected: String) {
        assertEquals(expected, CountdownFormatter.string(seconds))
    }

    @Test
    fun countdownTimerPausesAndFinishes() {
        val start = Instant.ofEpochSecond(0)
        var timer = CountdownTimer(60.0)
        assertEquals(60.0, timer.remaining(start.plusSeconds(30)), "Not started yet")
        timer = timer.start(start).pause(start.plusSeconds(20))
        assertEquals(40.0, timer.remaining(start.plusSeconds(500)), "Paused time doesn't count")
        timer = timer.start(start.plusSeconds(100))
        assertEquals(30.0, timer.remaining(start.plusSeconds(110)))
        assertTrue(timer.isFinished(start.plusSeconds(200)))
        assertEquals(0.0, timer.remaining(start.plusSeconds(200)))
        timer = timer.reset()
        assertTrue(!timer.hasProgress && timer.remaining(start) == 60.0)
    }

    @Test
    fun countdownTimerIgnoresInvalidDurationsAndRepeatedStarts() {
        val start = Instant.ofEpochSecond(0)
        assertTrue(CountdownTimer(-5.0).isFinished(start))
        assertTrue(CountdownTimer(Double.NaN).isFinished(start))
        val running = CountdownTimer(10.0).start(start)
        assertEquals(running, running.start(start.plusSeconds(5)), "Starting twice keeps the first start")
        val finished = CountdownTimer(10.0).start(start).pause(start.plusSeconds(20))
        assertFalse(finished.start(start.plusSeconds(30)).isRunning, "A finished timer doesn't restart")
    }

    @Test
    fun recipeText() {
        val recipe = RecipePayload(
            title = "Pasta",
            summary = "Quick.",
            servings = 4,
            ingredients = listOf(
                RecipeIngredient(name = "spaghetti", quantity = 450.0, unit = RecipeUnit.Gram),
                RecipeIngredient(name = "olive oil", quantity = 3.0, unit = RecipeUnit.Tablespoon),
                RecipeIngredient(name = "garlic", quantity = 4.0, note = "sliced"),
                RecipeIngredient(name = "lemon juice", quantity = 0.25, unit = RecipeUnit.Cup),
                RecipeIngredient(name = "salt", note = "to taste"),
            ),
            steps = listOf(RecipeStep(text = "Boil."), RecipeStep(text = "Toss.")),
        )
        assertEquals("Serves 4 · 2 steps", RecipeText.servingsAndSteps(recipe))
        assertEquals("5 ingredients", RecipeText.ingredientCount(recipe))
        assertEquals("spaghetti, olive oil, garlic, lemon juice, and more", RecipeText.ingredientPreview(recipe))
        assertEquals(MeasurementSystem.Us, RecipeText.preferredSystem(recipe))
        assertEquals("1/4 cup", RecipeText.quantityText(recipe.ingredients[3]))
        assertTrue(RecipeText.quantityText(recipe.ingredients[4]).isEmpty())
        assertEquals("garlic (sliced)", RecipeText.nameText(recipe.ingredients[2]))
        val text = RecipeText.plainText(recipe)
        assertTrue(text.startsWith("Pasta\nServes 4\n\nIngredients\n- 450 g spaghetti"), text)
        assertTrue(text.contains("\n2. Toss."))
        assertTrue(text.endsWith("Notes\nQuick."))
    }

    @ParameterizedTest
    @MethodSource("skyCases")
    @DisplayName("Weather sky follows the condition symbol")
    fun weatherSky(symbol: String, expected: WeatherSky) {
        assertEquals(expected, WeatherSky.from(symbol))
    }

    @Test
    fun weatherAndCardText() {
        assertEquals("18°", WeatherText.temperature(17.6))
        assertEquals("-3°", WeatherText.temperature(-2.5))
        assertEquals("--", WeatherText.temperature(Double.POSITIVE_INFINITY))
        assertEquals("H:20°  L:13°", WeatherText.highLow(WeatherPayload.Current(temperature = 1.0, condition = "", symbolName = "", high = 20.0, low = 13.0)))
        assertNull(WeatherText.highLow(WeatherPayload.Current(temperature = 1.0, condition = "", symbolName = "")))
        assertEquals("1 step", CardText.count(1, "step", "steps"))
        assertEquals("example.com", CardText.domain("https://www.example.com/a"))
        assertEquals("https://example.com/favicon.ico", CardText.faviconUrl("https://example.com/page"))
        assertNull(CardText.faviconUrl("mailto:sam@example.com"))
    }

    @ParameterizedTest
    @MethodSource("starCases")
    @DisplayName("Star ratings round to the nearest half star")
    fun ratingStars(rating: Double, expected: String) {
        val symbols = RatingStars.stars(rating).joinToString("") {
            when (it) {
                RatingStars.Star.Filled -> "F"
                RatingStars.Star.Half -> "H"
                RatingStars.Star.Empty -> "E"
            }
        }
        assertEquals(expected, symbols)
    }

    @Test
    fun ratingAccessibilityText() {
        assertEquals("4.6 out of 5, 1,820 reviews", RatingStars.accessibilityText(4.6, 1_820))
        assertEquals("3.0 out of 5, 1 review", RatingStars.accessibilityText(3.0, 1))
        assertEquals("4.0 out of 5", RatingStars.accessibilityText(4.0, null))
    }

    companion object {
        @JvmStatic
        fun countdownCases(): List<Arguments> = listOf(
            Arguments.of(599.0, "9:59"),
            Arguments.of(599.2, "10:00"),
            Arguments.of(0.0, "0:00"),
            Arguments.of(3_723.0, "1:02:03"),
            Arguments.of(-5.0, "0:00"),
            Arguments.of(Double.NaN, "0:00"),
        )

        @JvmStatic
        fun skyCases(): List<Arguments> = listOf(
            Arguments.of("sun.max", WeatherSky.Clear),
            Arguments.of("cloud.sun", WeatherSky.PartlyCloudy),
            Arguments.of("cloud", WeatherSky.Cloudy),
            Arguments.of("cloud.rain", WeatherSky.Rain),
            Arguments.of("cloud.drizzle", WeatherSky.Rain),
            Arguments.of("cloud.snow", WeatherSky.Snow),
            Arguments.of("cloud.bolt.rain", WeatherSky.Storm),
            Arguments.of("moon.stars", WeatherSky.Night),
            Arguments.of("cloud.fog", WeatherSky.Fog),
            Arguments.of("questionmark", WeatherSky.Cloudy),
        )

        @JvmStatic
        fun starCases(): List<Arguments> = listOf(
            Arguments.of(4.6, "FFFFH"),
            Arguments.of(4.8, "FFFFF"),
            Arguments.of(0.0, "EEEEE"),
            Arguments.of(9.0, "FFFFF"),
            Arguments.of(-1.0, "EEEEE"),
            Arguments.of(Double.NaN, "EEEEE"),
        )
    }
}
