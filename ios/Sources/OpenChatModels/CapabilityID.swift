import Foundation

/// Stable identifiers that link artifacts and tools to the renderers registered in `OpenChatUI`.
public enum CapabilityID {
    public static let chart = "charts.chart"
    public static let map = "maps.map"
    public static let placeList = "maps.places"
    public static let imageCarousel = "cards.images"
    public static let weather = "cards.weather"
    public static let recipe = "cards.recipe"
    public static let quiz = "cards.quiz"
    public static let stepCards = "cards.steps"
    public static let linkPreview = "cards.link"
    public static let messageDraft = "cards.message-draft"
    public static let translation = "cards.translation"
    public static let sports = "cards.sports"
    public static let productCard = "cards.product"
    public static let reminders = "connectors.reminders"
    public static let calendar = "connectors.calendar"
    public static let location = "connectors.location"
    public static let health = "connectors.health"
    public static let interactiveWidget = "artifacts.widget"
    public static let artifact = "artifacts.artifact"
    public static let file = "artifacts.file"
}
