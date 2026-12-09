package dev.openchatui.cards

import dev.openchatui.core.CapabilityContext
import dev.openchatui.core.CapabilityResult
import dev.openchatui.core.ChatCapability
import dev.openchatui.core.SportsDataProvider
import dev.openchatui.core.SportsQuery
import dev.openchatui.core.WeatherDataProvider
import dev.openchatui.core.WeatherQuery
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.ArtifactItem
import dev.openchatui.models.ArtifactKind
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.ImageCarouselPayload
import dev.openchatui.models.LinkPreviewPayload
import dev.openchatui.models.MessageDraftPayload
import dev.openchatui.models.ProductCardPayload
import dev.openchatui.models.QuizPayload
import dev.openchatui.models.RecipeIngredient
import dev.openchatui.models.RecipePayload
import dev.openchatui.models.RecipeStep
import dev.openchatui.models.RecipeUnit
import dev.openchatui.models.SportsPayload
import dev.openchatui.models.StepCardPayload
import dev.openchatui.models.TemperatureUnit
import dev.openchatui.models.TranslationPayload
import dev.openchatui.models.WeatherPayload
import dev.openchatui.models.arrayValue
import dev.openchatui.models.decodePayload
import dev.openchatui.models.get
import dev.openchatui.models.parseJsonValue
import dev.openchatui.models.stringValue
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource

private suspend fun run(capability: ChatCapability, json: String): CapabilityResult =
    capability.execute(capability.tools[0].name, json, CapabilityContext(conversationId = UUID.randomUUID()))

private fun requiredKeys(capability: ChatCapability): Set<String> =
    capability.tools[0].parameters.jsonValue["required"]?.arrayValue?.mapNotNull { it.stringValue }?.toSet() ?: emptySet()

private fun onlyArtifact(result: CapabilityResult, capabilityId: String): ArtifactItem {
    assertFalse(result.isError, result.output)
    val artifact = result.artifacts.single()
    assertEquals(capabilityId, artifact.capabilityId)
    assertEquals(ArtifactKind.InlineWidget, artifact.kind)
    return artifact
}

@DisplayName("Card capabilities")
class CardCapabilityTest {
    @Test
    @DisplayName("Every standard card capability owns one uniquely named, always-allowed tool")
    fun standardCapabilities() {
        val capabilities = StandardCards.capabilities()
        assertEquals(10, capabilities.size)
        val tools = capabilities.flatMap { it.tools }.map { it.name }
        assertEquals(tools.size, tools.toSet().size)
        assertTrue(capabilities.all { it.defaultApprovalPolicy == ApprovalPolicy.AlwaysAllow && it.tools.size == 1 })
        assertEquals(
            setOf(
                CapabilityId.IMAGE_CAROUSEL, CapabilityId.WEATHER, CapabilityId.RECIPE, CapabilityId.QUIZ,
                CapabilityId.STEP_CARDS, CapabilityId.LINK_PREVIEW, CapabilityId.MESSAGE_DRAFT,
                CapabilityId.TRANSLATION, CapabilityId.SPORTS, CapabilityId.PRODUCT_CARD,
            ),
            capabilities.map { it.id }.toSet(),
        )
    }

    @ParameterizedTest
    @ValueSource(strings = ["{not json", "{}", "[]", ""])
    @DisplayName("Malformed or empty arguments return a plain error instead of a card")
    fun malformedArguments(json: String) = runTest {
        for (capability in StandardCards.capabilities()) {
            val result = run(capability, json)
            assertTrue(result.isError, "${capability.id} accepted $json")
            assertTrue(result.artifacts.isEmpty())
            assertNotNull(parseJsonValue(result.output)?.get("error")?.stringValue)
        }
    }

    // Recipes

    @Test
    fun recipeRoundTripsAndFillsMissingIds() = runTest {
        val capability = RecipeCapability()
        assertEquals(setOf("title", "servings", "ingredients", "steps"), requiredKeys(capability))
        val json = """
            {"title":"Pancakes","servings":2,"summary":"Fluffy.","ingredients":[
              {"id":"i1","name":"flour","quantity":1.5,"unit":"cup"},
              {"id":"i2","name":"eggs","quantity":2},
              {"id":"i3","name":"salt","note":"a pinch"}],
             "steps":[{"id":"s1","text":"Mix.","timerSeconds":60},{"id":"s2","text":"Cook."}]}
        """.trimIndent()
        val artifact = onlyArtifact(run(capability, json), CapabilityId.RECIPE)
        val expected = RecipePayload(
            title = "Pancakes",
            summary = "Fluffy.",
            servings = 2,
            ingredients = listOf(
                RecipeIngredient(id = "i1", name = "flour", quantity = 1.5, unit = RecipeUnit.Cup),
                RecipeIngredient(id = "i2", name = "eggs", quantity = 2.0),
                RecipeIngredient(id = "i3", name = "salt", note = "a pinch"),
            ),
            steps = listOf(RecipeStep(id = "s1", text = "Mix.", timerSeconds = 60), RecipeStep(id = "s2", text = "Cook.")),
        )
        assertEquals(expected, artifact.decodePayload<RecipePayload>())

        val withoutIds = """{"title":"Toast","servings":1,"ingredients":[{"name":"bread"}],"steps":[{"text":"Toast it."}]}"""
        val decoded = onlyArtifact(run(capability, withoutIds), CapabilityId.RECIPE).decodePayload<RecipePayload>()
        assertTrue(decoded.ingredients[0].id.isNotEmpty())
        assertTrue(decoded.steps[0].id.isNotEmpty())
    }

    @Test
    fun recipeRejectsZeroServingsAndUnknownUnits() = runTest {
        val zero = """{"title":"X","servings":0,"ingredients":[{"name":"a"}],"steps":[{"text":"b"}]}"""
        assertTrue(run(RecipeCapability(), zero).isError)
        val badUnit = """{"title":"X","servings":2,"ingredients":[{"name":"a","quantity":1,"unit":"handful"}],"steps":[{"text":"b"}]}"""
        assertTrue(run(RecipeCapability(), badUnit).isError)
    }

    // Quizzes

    @Test
    fun quizRoundTripsAndDefaultsMode() = runTest {
        val capability = QuizCapability()
        assertEquals(setOf("title"), requiredKeys(capability))
        val json = """{"title":"Planets","questions":[{"id":"q1","prompt":"Closest to the Sun?","choices":["Venus","Mercury"],"correctIndex":1,"hint":"Smallest."}]}"""
        val payload = onlyArtifact(run(capability, json), CapabilityId.QUIZ).decodePayload<QuizPayload>()
        assertEquals(
            QuizPayload(
                title = "Planets",
                defaultMode = QuizPayload.Mode.Quiz,
                questions = listOf(QuizPayload.Question(id = "q1", prompt = "Closest to the Sun?", choices = listOf("Venus", "Mercury"), correctIndex = 1, hint = "Smallest.")),
            ),
            payload,
        )

        val cardsOnly = """{"title":"Terms","defaultMode":"quiz","flashcards":[{"front":"A","back":"B"}]}"""
        val flash = onlyArtifact(run(capability, cardsOnly), CapabilityId.QUIZ).decodePayload<QuizPayload>()
        assertEquals(QuizPayload.Mode.Flashcards, flash.defaultMode)
        assertEquals(1, flash.flashcards.size)
    }

    @ParameterizedTest
    @ValueSource(
        strings = [
            """{"title":"T","questions":[{"prompt":"P","choices":["A","B"],"correctIndex":2}]}""",
            """{"title":"T","questions":[{"prompt":"P","choices":["A"],"correctIndex":0}]}""",
            """{"title":"T","questions":[],"flashcards":[]}""",
        ],
    )
    @DisplayName("Quiz questions with an out-of-range answer or a single choice are rejected")
    fun invalidQuiz(json: String) = runTest {
        assertTrue(run(QuizCapability(), json).isError)
    }

    // Step cards

    @Test
    fun stepCardsRoundTrip() = runTest {
        val capability = StepCardsCapability()
        assertEquals(setOf("title", "steps"), requiredKeys(capability))
        val json = """{"title":"Tire","steps":[{"id":"a","title":"Remove","detail":"Pull it out."},{"id":"b","title":"Replace","detail":"Seat it."}]}"""
        val payload = onlyArtifact(run(capability, json), CapabilityId.STEP_CARDS).decodePayload<StepCardPayload>()
        assertEquals(
            StepCardPayload(
                "Tire",
                listOf(StepCardPayload.Step(id = "a", title = "Remove", detail = "Pull it out."), StepCardPayload.Step(id = "b", title = "Replace", detail = "Seat it.")),
            ),
            payload,
        )
        assertTrue(run(capability, """{"title":"Tire","steps":[]}""").isError)
    }

    // Message drafts

    @Test
    fun messageDraftRoundTripsWithoutRecipients() = runTest {
        val capability = MessageDraftCapability()
        assertEquals(setOf("channel", "body"), requiredKeys(capability))
        val json = """{"channel":"email","approach":"Polite","subject":"Faucet","body":"Hi Sam"}"""
        val payload = onlyArtifact(run(capability, json), CapabilityId.MESSAGE_DRAFT).decodePayload<MessageDraftPayload>()
        assertEquals(MessageDraftPayload(channel = MessageDraftPayload.Channel.Email, approach = "Polite", subject = "Faucet", body = "Hi Sam"), payload)
        assertTrue(run(capability, """{"channel":"email","body":"   "}""").isError)
        assertTrue(run(capability, """{"channel":"fax","body":"Hi"}""").isError)
    }

    @Test
    fun messageDraftShareTextAndComposeLinks() {
        val email = MessageDraftPayload(channel = MessageDraftPayload.Channel.Email, subject = "Faucet", body = "Hi")
        assertEquals("Subject: Faucet\n\nHi", MessageDraftText.shareText(email))
        val text = MessageDraftPayload(channel = MessageDraftPayload.Channel.TextMessage, subject = "Ignored", body = "Hi")
        assertEquals("Hi", MessageDraftText.shareText(text))
        assertEquals("Send email", MessageDraftText.sendTitle(MessageDraftPayload.Channel.Email))
        assertEquals("Send text", MessageDraftText.sendTitle(MessageDraftPayload.Channel.TextMessage))

        val addressed = email.copy(recipients = listOf("sam@example.com"), body = "See you at 5 & bring snacks")
        assertEquals("mailto:sam@example.com?subject=Faucet&body=See%20you%20at%205%20%26%20bring%20snacks", MessageDraftText.composeUri(addressed))
        assertEquals("smsto:+15551234567?body=Hi", MessageDraftText.composeUri(text.copy(recipients = listOf("+15551234567"))))
    }

    // Translations

    @Test
    fun translationRoundTrip() = runTest {
        val capability = TranslationCapability()
        assertEquals(setOf("sourceText", "sourceLanguage", "translatedText", "targetLanguage"), requiredKeys(capability))
        val json = """{"sourceText":"Hello","sourceLanguage":"English","translatedText":"Olá","targetLanguage":"Portuguese"}"""
        val payload = onlyArtifact(run(capability, json), CapabilityId.TRANSLATION).decodePayload<TranslationPayload>()
        assertEquals(TranslationPayload("Hello", "English", "Olá", "Portuguese"), payload)
        assertTrue(run(capability, """{"sourceText":"Hello","sourceLanguage":"English","translatedText":"","targetLanguage":"Portuguese"}""").isError)
    }

    // Sports

    @Test
    fun sportsRoundTripsIsoDates() = runTest {
        val capability = SportsCapability()
        assertEquals(setOf("kind", "league"), requiredKeys(capability))
        val json = """{"kind":"schedule","league":"Sample","games":[{"id":"g1","home":{"name":"Hawks","abbreviation":"HCH"},"away":{"name":"Lions"},"status":"scheduled","startDate":"2026-12-10T19:30:00Z"}]}"""
        val payload = onlyArtifact(run(capability, json), CapabilityId.SPORTS).decodePayload<SportsPayload>()
        val start = Instant.ofEpochSecond(1_796_931_000)
        assertEquals(
            SportsPayload(
                kind = SportsPayload.Kind.Schedule,
                league = "Sample",
                games = listOf(
                    SportsPayload.Game(
                        id = "g1",
                        home = SportsPayload.Team("Hawks", "HCH"),
                        away = SportsPayload.Team("Lions"),
                        status = SportsPayload.Game.Status.Scheduled,
                        startDate = start,
                    ),
                ),
            ),
            payload,
        )
        assertTrue(run(capability, """{"kind":"scoreboard","league":"Sample"}""").isError)
    }

    @Test
    fun sportsUsesProviderForQueries() = runTest {
        val provider = object : SportsDataProvider {
            override suspend fun sports(query: SportsQuery): SportsPayload = SportsPayload(
                kind = query.kind,
                league = query.league,
                standings = listOf(SportsPayload.Standing(team = SportsPayload.Team(query.team ?: "?"), rank = 1, wins = 3, losses = 1)),
            )
        }
        val capability = SportsCapability(provider)
        assertEquals(setOf("kind", "league"), requiredKeys(capability))
        val payload = onlyArtifact(run(capability, """{"kind":"standings","league":"Sample","team":"Hawks"}"""), CapabilityId.SPORTS).decodePayload<SportsPayload>()
        assertEquals(SportsPayload.Kind.Standings, payload.kind)
        assertEquals("Hawks", payload.standings.first().team.name)
    }

    @Test
    fun sportsText() {
        val hawks = SportsPayload.Team("Hawks", "HCH")
        val lions = SportsPayload.Team("Lions")
        val final = SportsPayload.Game(home = hawks, away = lions, homeScore = 98, awayScore = 102, status = SportsPayload.Game.Status.Final)
        assertEquals(SportsText.Side.Away, SportsText.winner(final))
        assertEquals("Final", SportsText.status(final))
        assertEquals("Lions at HCH", SportsText.matchup(final))
        val live = SportsPayload.Game(home = hawks, away = lions, homeScore = 50, awayScore = 50, status = SportsPayload.Game.Status.Live, detail = "3rd quarter")
        assertEquals(null, SportsText.winner(live))
        assertEquals("Live · 3rd quarter", SportsText.status(live))
        val scheduled = SportsPayload.Game(home = hawks, away = lions, status = SportsPayload.Game.Status.Scheduled, startDate = Instant.now())
        assertEquals(null, SportsText.status(scheduled))
    }

    // Products

    @Test
    fun productsRoundTripAndPickLayout() = runTest {
        val capability = ProductCardCapability()
        assertEquals(setOf("products"), requiredKeys(capability))
        val json = """{"layout":"comparison","products":[{"id":"p1","name":"Quiet One","price":"$249","rating":4.6,"highlights":["30-hour battery"]},{"id":"p2","name":"Studio Air"}]}"""
        val payload = onlyArtifact(run(capability, json), CapabilityId.PRODUCT_CARD).decodePayload<ProductCardPayload>()
        assertEquals(
            ProductCardPayload(
                layout = ProductCardPayload.Layout.Comparison,
                products = listOf(
                    ProductCardPayload.Product(id = "p1", name = "Quiet One", price = "$249", rating = 4.6, highlights = listOf("30-hour battery")),
                    ProductCardPayload.Product(id = "p2", name = "Studio Air"),
                ),
            ),
            payload,
        )
        assertEquals(ProductCardPayload.Layout.Single, ProductCardCapability.defaultLayout(1))
        assertEquals(ProductCardPayload.Layout.Comparison, ProductCardCapability.defaultLayout(3))
        assertEquals(ProductCardPayload.Layout.Carousel, ProductCardCapability.defaultLayout(4))
        val single = onlyArtifact(run(capability, """{"products":[{"name":"Solo"}]}"""), CapabilityId.PRODUCT_CARD)
        assertEquals(ProductCardPayload.Layout.Single, single.decodePayload<ProductCardPayload>().layout)
    }

    // Images, links, weather

    @Test
    fun imagesDropNonWebUrls() = runTest {
        val json = """{"images":[{"id":"a","url":"https://example.com/a.jpg"},{"id":"b","url":"file:///etc/passwd"},{"id":"c","url":"content://media/1"}]}"""
        val payload = onlyArtifact(run(ImageCarouselCapability(), json), CapabilityId.IMAGE_CAROUSEL).decodePayload<ImageCarouselPayload>()
        assertEquals(listOf("a"), payload.images.map { it.id })
        assertTrue(run(ImageCarouselCapability(), """{"images":[{"url":"javascript:alert(1)"}]}""").isError)
        assertTrue(run(ImageCarouselCapability(), """{"images":[{"url":"https://"}]}""").isError)
    }

    @Test
    fun linkPreviewsMakeOneCardPerWebLink() = runTest {
        val json = """{"links":[{"url":"https://www.example.com/a","title":"A"},{"url":"https://example.org/b","title":"B"},{"url":"ftp://example.net/c","title":"C"}]}"""
        val result = run(LinkPreviewCapability(), json)
        assertFalse(result.isError)
        assertEquals(listOf("A", "B"), result.artifacts.map { it.title })
        assertTrue(result.artifacts.all { it.capabilityId == CapabilityId.LINK_PREVIEW })
        assertEquals("example.com", result.artifacts.first().decodePayload<LinkPreviewPayload>().domain)
    }

    @Test
    fun weatherUsesProviderWhenConfigured() = runTest {
        val provider = object : WeatherDataProvider {
            override suspend fun weather(query: WeatherQuery): WeatherPayload =
                WeatherPayload(locationName = query.locationName, unit = query.unit, current = WeatherPayload.Current(temperature = 21.0, condition = "Sunny", symbolName = "sun.max"))
        }
        val capability = WeatherCapability(provider)
        assertEquals(setOf("location"), requiredKeys(capability))
        val payload = onlyArtifact(run(capability, """{"location":"Lisbon","unit":"celsius"}"""), CapabilityId.WEATHER).decodePayload<WeatherPayload>()
        assertEquals("Lisbon", payload.locationName)
        assertEquals(TemperatureUnit.Celsius, payload.unit)

        val manual = """{"locationName":"Oslo","unit":"celsius","current":{"temperature":-2,"condition":"Snow","symbolName":"cloud.snow"}}"""
        val fromPayload = onlyArtifact(run(WeatherCapability(), manual), CapabilityId.WEATHER).decodePayload<WeatherPayload>()
        assertEquals(-2.0, fromPayload.current.temperature)
        assertTrue(fromPayload.hourly.isEmpty())
    }

    @Test
    fun weatherProviderFailureIsPlain() = runTest {
        val provider = object : WeatherDataProvider {
            override suspend fun weather(query: WeatherQuery): WeatherPayload = throw IllegalStateException("HTTP 503 from api.example.com")
        }
        val result = run(WeatherCapability(provider), """{"location":"Lisbon"}""")
        assertTrue(result.isError)
        assertFalse(result.output.contains("503"))
    }
}
