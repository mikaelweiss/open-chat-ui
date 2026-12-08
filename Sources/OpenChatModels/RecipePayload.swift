import Foundation

public enum MeasurementSystem: String, Sendable, Hashable, Codable, CaseIterable {
    case us
    case metric

    public var displayName: String {
        self == .us ? "US" : "Metric"
    }
}

public enum RecipeUnit: String, Sendable, Hashable, Codable, CaseIterable {
    case teaspoon
    case tablespoon
    case fluidOunce
    case cup
    case pint
    case quart
    case gallon
    case milliliter
    case liter
    case ounce
    case pound
    case gram
    case kilogram

    public enum Dimension: Sendable, Hashable {
        case volume
        case mass
    }

    public var dimension: Dimension {
        switch self {
        case .teaspoon, .tablespoon, .fluidOunce, .cup, .pint, .quart, .gallon, .milliliter, .liter: return .volume
        case .ounce, .pound, .gram, .kilogram: return .mass
        }
    }

    public var system: MeasurementSystem {
        switch self {
        case .milliliter, .liter, .gram, .kilogram: return .metric
        default: return .us
        }
    }

    /// Size of one unit in milliliters (volume) or grams (mass).
    public var baseFactor: Double {
        switch self {
        case .teaspoon: return 4.928_92
        case .tablespoon: return 14.786_8
        case .fluidOunce: return 29.573_5
        case .cup: return 236.588
        case .pint: return 473.176
        case .quart: return 946.353
        case .gallon: return 3_785.41
        case .milliliter: return 1
        case .liter: return 1_000
        case .ounce: return 28.349_5
        case .pound: return 453.592
        case .gram: return 1
        case .kilogram: return 1_000
        }
    }

    public var abbreviation: String {
        switch self {
        case .teaspoon: return "tsp"
        case .tablespoon: return "tbsp"
        case .fluidOunce: return "fl oz"
        case .cup: return "cup"
        case .pint: return "pt"
        case .quart: return "qt"
        case .gallon: return "gal"
        case .milliliter: return "mL"
        case .liter: return "L"
        case .ounce: return "oz"
        case .pound: return "lb"
        case .gram: return "g"
        case .kilogram: return "kg"
        }
    }
}

public struct RecipeIngredient: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var name: String
    /// `nil` for "to taste" style ingredients.
    public var quantity: Double?
    /// `nil` for counted items such as "2 eggs".
    public var unit: RecipeUnit?
    public var note: String?

    public init(id: String = UUID().uuidString, name: String, quantity: Double? = nil, unit: RecipeUnit? = nil, note: String? = nil) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.note = note
    }
}

public struct RecipeStep: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var text: String
    public var timerSeconds: Int?

    public init(id: String = UUID().uuidString, text: String, timerSeconds: Int? = nil) {
        self.id = id
        self.text = text
        self.timerSeconds = timerSeconds
    }
}

public struct RecipePayload: Sendable, Hashable, Codable {
    public var title: String
    public var summary: String?
    public var servings: Int
    public var prepMinutes: Int?
    public var cookMinutes: Int?
    public var imageURL: URL?
    public var ingredients: [RecipeIngredient]
    public var steps: [RecipeStep]

    public init(title: String, summary: String? = nil, servings: Int, prepMinutes: Int? = nil, cookMinutes: Int? = nil, imageURL: URL? = nil, ingredients: [RecipeIngredient], steps: [RecipeStep]) {
        self.title = title
        self.summary = summary
        self.servings = servings
        self.prepMinutes = prepMinutes
        self.cookMinutes = cookMinutes
        self.imageURL = imageURL
        self.ingredients = ingredients
        self.steps = steps
    }

    public var totalMinutes: Int? {
        guard prepMinutes != nil || cookMinutes != nil else { return nil }
        return (prepMinutes ?? 0) + (cookMinutes ?? 0)
    }
}

/// Pure math for the "Start cooking" sheet: servings rescaling and US/Metric conversion.
public enum RecipeScaler {
    public static let minimumServings = 1
    public static let maximumServings = 99

    /// Returns a copy with every quantity multiplied by `servings / recipe.servings`.
    public static func scale(_ recipe: RecipePayload, toServings servings: Int) -> RecipePayload {
        let target = min(max(servings, minimumServings), maximumServings)
        let original = max(recipe.servings, 1)
        let factor = Double(target) / Double(original)
        var result = recipe
        result.servings = target
        result.ingredients = recipe.ingredients.map { ingredient in
            var scaled = ingredient
            scaled.quantity = ingredient.quantity.map { $0 * factor }
            return scaled
        }
        return result
    }

    public static func convert(_ recipe: RecipePayload, to system: MeasurementSystem) -> RecipePayload {
        var result = recipe
        result.ingredients = recipe.ingredients.map { convert($0, to: system) }
        return result
    }

    /// Converts an ingredient to the most readable unit in the target system.
    /// Ingredients without a unit or quantity, or already in the target system, are unchanged.
    public static func convert(_ ingredient: RecipeIngredient, to system: MeasurementSystem) -> RecipeIngredient {
        guard let unit = ingredient.unit, let quantity = ingredient.quantity, unit.system != system else {
            return ingredient
        }
        let base = quantity * unit.baseFactor
        let targetUnit = preferredUnit(forBaseAmount: base, dimension: unit.dimension, system: system)
        var converted = ingredient
        converted.unit = targetUnit
        converted.quantity = base / targetUnit.baseFactor
        return converted
    }

    static func preferredUnit(forBaseAmount base: Double, dimension: RecipeUnit.Dimension, system: MeasurementSystem) -> RecipeUnit {
        switch (system, dimension) {
        case (.metric, .volume):
            return base >= 1_000 ? .liter : .milliliter
        case (.metric, .mass):
            return base >= 1_000 ? .kilogram : .gram
        case (.us, .volume):
            if base >= RecipeUnit.gallon.baseFactor { return .gallon }
            if base >= RecipeUnit.cup.baseFactor / 4 - 0.5 { return .cup }
            if base >= RecipeUnit.tablespoon.baseFactor - 0.05 { return .tablespoon }
            return .teaspoon
        case (.us, .mass):
            return base >= RecipeUnit.pound.baseFactor - 0.5 ? .pound : .ounce
        }
    }

    /// Formats a quantity for display: kitchen fractions for US and counted items, decimals for metric.
    public static func formatQuantity(_ value: Double, unit: RecipeUnit?) -> String {
        guard value.isFinite, value > 0 else { return "0" }
        if let unit, unit.system == .metric {
            return formatMetric(value, unit: unit)
        }
        return formatFraction(value)
    }

    /// Full ingredient line, for example "1 1/2 cup flour (sifted)".
    public static func displayText(for ingredient: RecipeIngredient) -> String {
        var pieces: [String] = []
        if let quantity = ingredient.quantity {
            pieces.append(formatQuantity(quantity, unit: ingredient.unit))
        }
        if let unit = ingredient.unit {
            pieces.append(unit.abbreviation)
        }
        pieces.append(ingredient.name)
        var line = pieces.joined(separator: " ")
        if let note = ingredient.note, !note.isEmpty {
            line += " (\(note))"
        }
        return line
    }

    static func formatFraction(_ value: Double) -> String {
        var whole = Int(value.rounded(.down))
        var eighths = Int(((value - Double(whole)) * 8).rounded())
        if eighths == 8 {
            whole += 1
            eighths = 0
        }
        if whole == 0 && eighths == 0 {
            eighths = 1
        }
        let fraction: String
        switch eighths {
        case 1: fraction = "1/8"
        case 2: fraction = "1/4"
        case 3: fraction = "3/8"
        case 4: fraction = "1/2"
        case 5: fraction = "5/8"
        case 6: fraction = "3/4"
        case 7: fraction = "7/8"
        default: fraction = ""
        }
        if whole == 0 { return fraction }
        return fraction.isEmpty ? "\(whole)" : "\(whole) \(fraction)"
    }

    static func formatMetric(_ value: Double, unit: RecipeUnit) -> String {
        switch unit {
        case .liter, .kilogram:
            return trimmed((value * 100).rounded() / 100)
        default:
            if value >= 10 { return String(Int(value.rounded())) }
            return trimmed(max(0.5, (value * 2).rounded() / 2))
        }
    }

    private static func trimmed(_ value: Double) -> String {
        if value.rounded() == value { return String(Int(value)) }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
