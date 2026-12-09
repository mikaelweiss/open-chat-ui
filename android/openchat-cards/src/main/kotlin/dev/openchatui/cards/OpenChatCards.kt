package dev.openchatui.cards

import dev.openchatui.core.ChatCapability
import dev.openchatui.core.SportsDataProvider
import dev.openchatui.core.WeatherDataProvider
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.ImageCarouselPayload
import dev.openchatui.models.LinkPreviewPayload
import dev.openchatui.models.MessageDraftPayload
import dev.openchatui.models.ProductCardPayload
import dev.openchatui.models.QuizPayload
import dev.openchatui.models.RecipePayload
import dev.openchatui.models.SportsPayload
import dev.openchatui.models.StepCardPayload
import dev.openchatui.models.TranslationPayload
import dev.openchatui.models.WeatherPayload
import dev.openchatui.ui.foundation.CapabilityViewRegistry

/**
 * Registers every standard card renderer and returns the matching capabilities to pass to
 * `OpenChatConfiguration(capabilities = ...)`.
 *
 * ```kotlin
 * val registry = CapabilityViewRegistry()
 * val capabilities = registry.registerStandardCards()
 * ```
 *
 * @param weatherProvider Live weather for `show_weather`. Without one, the model must supply the full forecast.
 * @param sportsProvider Live scores for `show_sports`. Without one, the model must supply results.
 */
public fun CapabilityViewRegistry.registerStandardCards(
    weatherProvider: WeatherDataProvider? = null,
    sportsProvider: SportsDataProvider? = null,
): List<ChatCapability> {
    registerCard<ImageCarouselPayload>(CapabilityId.IMAGE_CAROUSEL) { payload, _, context -> ImageCarouselCardView(payload, context) }
    registerCard<WeatherPayload>(CapabilityId.WEATHER) { payload, _, context -> WeatherCardView(payload, context) }
    registerCard<RecipePayload>(CapabilityId.RECIPE) { payload, artifact, context -> RecipeCardView(payload, artifact.id, context) }
    registerCard<QuizPayload>(CapabilityId.QUIZ) { payload, artifact, context -> QuizFlashcardsCardView(payload, artifact.id, context) }
    registerCard<StepCardPayload>(CapabilityId.STEP_CARDS) { payload, _, context -> StepWalkthroughCardView(payload, context) }
    registerCard<LinkPreviewPayload>(CapabilityId.LINK_PREVIEW) { payload, _, context -> LinkPreviewCardView(payload, context) }
    registerCard<MessageDraftPayload>(CapabilityId.MESSAGE_DRAFT) { payload, _, context -> MessageDraftCardView(payload, context) }
    registerCard<TranslationPayload>(CapabilityId.TRANSLATION) { payload, artifact, context -> TranslationCardView(payload, artifact.id, context) }
    registerCard<SportsPayload>(CapabilityId.SPORTS) { payload, _, context -> SportsCardView(payload, context) }
    registerCard<ProductCardPayload>(CapabilityId.PRODUCT_CARD) { payload, _, context -> ProductCardView(payload, context) }
    return StandardCards.capabilities(weatherProvider, sportsProvider)
}
