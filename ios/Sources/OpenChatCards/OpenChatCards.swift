import Foundation
import SwiftUI
import OpenChatUI

extension CapabilityViewRegistry {
    /// Registers every standard card renderer and returns the matching capabilities to pass to
    /// `OpenChatConfiguration(capabilities:)`.
    ///
    /// ```swift
    /// let registry = CapabilityViewRegistry()
    /// let capabilities = registry.registerStandardCards()
    /// ```
    ///
    /// - Parameters:
    ///   - weatherProvider: Live weather for `show_weather`, for example `OpenChatWeatherKit`'s adapter.
    ///     Without one, the model must supply the full forecast.
    ///   - sportsProvider: Live scores for `show_sports`. Without one, the model must supply results.
    @discardableResult
    public func registerStandardCards(
        weatherProvider: (any WeatherDataProvider)? = nil,
        sportsProvider: (any SportsDataProvider)? = nil
    ) -> [any ChatCapability] {
        registerCard(capabilityID: CapabilityID.imageCarousel, payload: ImageCarouselPayload.self) { payload, _, context in
            ImageCarouselCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.weather, payload: WeatherPayload.self) { payload, _, context in
            WeatherCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.recipe, payload: RecipePayload.self) { payload, artifact, context in
            RecipeCardView(payload: payload, artifactID: artifact.id, context: context)
        }
        registerCard(capabilityID: CapabilityID.quiz, payload: QuizPayload.self) { payload, artifact, context in
            QuizFlashcardsCardView(payload: payload, artifactID: artifact.id, context: context)
        }
        registerCard(capabilityID: CapabilityID.stepCards, payload: StepCardPayload.self) { payload, _, context in
            StepWalkthroughCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.linkPreview, payload: LinkPreviewPayload.self) { payload, _, context in
            LinkPreviewCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.messageDraft, payload: MessageDraftPayload.self) { payload, _, context in
            MessageDraftCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.translation, payload: TranslationPayload.self) { payload, artifact, context in
            TranslationCardView(payload: payload, artifactID: artifact.id, context: context)
        }
        registerCard(capabilityID: CapabilityID.sports, payload: SportsPayload.self) { payload, _, context in
            SportsCardView(payload: payload, context: context)
        }
        registerCard(capabilityID: CapabilityID.productCard, payload: ProductCardPayload.self) { payload, _, context in
            ProductCardView(payload: payload, context: context)
        }
        return StandardCards.capabilities(weatherProvider: weatherProvider, sportsProvider: sportsProvider)
    }
}

/// The standard card capabilities without any view registration, for headless use and tests.
public enum StandardCards {
    public static func capabilities(
        weatherProvider: (any WeatherDataProvider)? = nil,
        sportsProvider: (any SportsDataProvider)? = nil
    ) -> [any ChatCapability] {
        [
            ImageCarouselCapability(),
            WeatherCapability(provider: weatherProvider),
            RecipeCapability(),
            QuizCapability(),
            StepCardsCapability(),
            LinkPreviewCapability(),
            MessageDraftCapability(),
            TranslationCapability(),
            SportsCapability(provider: sportsProvider),
            ProductCardCapability()
        ]
    }
}
