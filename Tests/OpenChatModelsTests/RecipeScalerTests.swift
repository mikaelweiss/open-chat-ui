import Foundation
import Testing
@testable import OpenChatModels

@Suite("RecipeScaler")
struct RecipeScalerTests {
    private func pancakes() -> RecipePayload {
        RecipePayload(
            title: "Pancakes",
            servings: 4,
            ingredients: [
                RecipeIngredient(id: "flour", name: "flour", quantity: 2, unit: .cup),
                RecipeIngredient(id: "eggs", name: "eggs", quantity: 2),
                RecipeIngredient(id: "salt", name: "salt", note: "to taste"),
                RecipeIngredient(id: "butter", name: "butter", quantity: 60, unit: .gram)
            ],
            steps: [RecipeStep(id: "mix", text: "Mix and cook.", timerSeconds: 120)]
        )
    }

    @Test func scalesEveryQuantityByServingsRatio() {
        let scaled = RecipeScaler.scale(pancakes(), toServings: 6)
        #expect(scaled.servings == 6)
        #expect(scaled.ingredients[0].quantity == 3)
        #expect(scaled.ingredients[1].quantity == 3)
        #expect(scaled.ingredients[2].quantity == nil)
        #expect(scaled.ingredients[3].quantity == 90)
        #expect(scaled.steps == pancakes().steps)
    }

    @Test func scalingDownAndBackRestoresOriginal() {
        let original = pancakes()
        let roundTrip = RecipeScaler.scale(RecipeScaler.scale(original, toServings: 1), toServings: 4)
        for (lhs, rhs) in zip(roundTrip.ingredients, original.ingredients) {
            #expect(abs((lhs.quantity ?? 0) - (rhs.quantity ?? 0)) < 1e-9)
        }
    }

    @Test func clampsServingsToSupportedRange() {
        #expect(RecipeScaler.scale(pancakes(), toServings: 0).servings == RecipeScaler.minimumServings)
        #expect(RecipeScaler.scale(pancakes(), toServings: -3).ingredients[0].quantity == 0.5)
        #expect(RecipeScaler.scale(pancakes(), toServings: 10_000).servings == RecipeScaler.maximumServings)
    }

    @Test func zeroServingRecipeDoesNotDivideByZero() {
        var recipe = pancakes()
        recipe.servings = 0
        let scaled = RecipeScaler.scale(recipe, toServings: 2)
        #expect(scaled.ingredients[0].quantity == 4)
        #expect(scaled.ingredients.allSatisfy { $0.quantity.map(\.isFinite) ?? true })
    }

    @Test func convertsUSVolumeToMetric() {
        let converted = RecipeScaler.convert(RecipeIngredient(name: "milk", quantity: 2, unit: .cup), to: .metric)
        #expect(converted.unit == .milliliter)
        #expect(abs((converted.quantity ?? 0) - 473.176) < 0.01)
        #expect(RecipeScaler.displayText(for: converted) == "473 mL milk")
    }

    @Test func largeMetricAmountsUseLitersAndKilograms() {
        let stock = RecipeScaler.convert(RecipeIngredient(name: "stock", quantity: 2, unit: .quart), to: .metric)
        #expect(stock.unit == .liter)
        #expect(RecipeScaler.formatQuantity(stock.quantity ?? 0, unit: stock.unit) == "1.89")

        let flour = RecipeScaler.convert(RecipeIngredient(name: "flour", quantity: 3, unit: .pound), to: .metric)
        #expect(flour.unit == .kilogram)
        #expect(RecipeScaler.formatQuantity(flour.quantity ?? 0, unit: flour.unit) == "1.36")
    }

    @Test func convertsMetricToReadableUSUnits() {
        let butter = RecipeScaler.convert(RecipeIngredient(name: "butter", quantity: 500, unit: .gram), to: .us)
        #expect(butter.unit == .pound)
        #expect(RecipeScaler.displayText(for: butter) == "1 1/8 lb butter")

        let yeast = RecipeScaler.convert(RecipeIngredient(name: "yeast", quantity: 7, unit: .gram), to: .us)
        #expect(yeast.unit == .ounce)
        #expect(RecipeScaler.formatQuantity(yeast.quantity ?? 0, unit: yeast.unit) == "1/4")

        let vanilla = RecipeScaler.convert(RecipeIngredient(name: "vanilla", quantity: 5, unit: .milliliter), to: .us)
        #expect(vanilla.unit == .teaspoon)
        #expect(RecipeScaler.formatQuantity(vanilla.quantity ?? 0, unit: vanilla.unit) == "1")

        let oil = RecipeScaler.convert(RecipeIngredient(name: "oil", quantity: 30, unit: .milliliter), to: .us)
        #expect(oil.unit == .tablespoon)
        #expect(RecipeScaler.formatQuantity(oil.quantity ?? 0, unit: oil.unit) == "2")

        let water = RecipeScaler.convert(RecipeIngredient(name: "water", quantity: 250, unit: .milliliter), to: .us)
        #expect(water.unit == .cup)
        #expect(RecipeScaler.formatQuantity(water.quantity ?? 0, unit: water.unit) == "1")
    }

    @Test func conversionRoundTripPreservesAmount() {
        for unit in RecipeUnit.allCases {
            let original = RecipeIngredient(name: "x", quantity: 3, unit: unit)
            let other: MeasurementSystem = unit.system == .us ? .metric : .us
            let back = RecipeScaler.convert(RecipeScaler.convert(original, to: other), to: unit.system)
            let originalBase = 3 * unit.baseFactor
            let backBase = (back.quantity ?? 0) * (back.unit?.baseFactor ?? 0)
            #expect(abs(originalBase - backBase) < 1e-6, "Round trip changed the amount for \(unit)")
            #expect(back.unit?.dimension == unit.dimension)
        }
    }

    @Test func leavesCountedAndSameSystemIngredientsUnchanged() {
        let eggs = RecipeIngredient(name: "eggs", quantity: 2)
        #expect(RecipeScaler.convert(eggs, to: .metric) == eggs)
        let flour = RecipeIngredient(name: "flour", quantity: 2, unit: .cup)
        #expect(RecipeScaler.convert(flour, to: .us) == flour)
        let salt = RecipeIngredient(name: "salt", unit: .teaspoon)
        #expect(RecipeScaler.convert(salt, to: .metric) == salt)
    }

    @Test func formatsKitchenFractions() {
        #expect(RecipeScaler.formatQuantity(1.5, unit: .cup) == "1 1/2")
        #expect(RecipeScaler.formatQuantity(0.33, unit: .cup) == "3/8")
        #expect(RecipeScaler.formatQuantity(0.25, unit: nil) == "1/4")
        #expect(RecipeScaler.formatQuantity(2.97, unit: .cup) == "3")
        #expect(RecipeScaler.formatQuantity(0.01, unit: .teaspoon) == "1/8")
        #expect(RecipeScaler.formatQuantity(3, unit: nil) == "3")
    }

    @Test func formatsMetricWithoutFalsePrecision() {
        #expect(RecipeScaler.formatQuantity(236.588, unit: .milliliter) == "237")
        #expect(RecipeScaler.formatQuantity(4.93, unit: .milliliter) == "5")
        #expect(RecipeScaler.formatQuantity(2.2, unit: .gram) == "2")
        #expect(RecipeScaler.formatQuantity(0.1, unit: .gram) == "0.5")
        #expect(RecipeScaler.formatQuantity(1.5, unit: .liter) == "1.5")
    }

    @Test func rejectsNonFiniteAndNonPositiveQuantities() {
        #expect(RecipeScaler.formatQuantity(.nan, unit: .cup) == "0")
        #expect(RecipeScaler.formatQuantity(.infinity, unit: .gram) == "0")
        #expect(RecipeScaler.formatQuantity(-1, unit: nil) == "0")
    }

    @Test func displayTextIncludesNote() {
        let ingredient = RecipeIngredient(name: "flour", quantity: 1.5, unit: .cup, note: "sifted")
        #expect(RecipeScaler.displayText(for: ingredient) == "1 1/2 cup flour (sifted)")
        #expect(RecipeScaler.displayText(for: RecipeIngredient(name: "salt", note: "to taste")) == "salt (to taste)")
    }
}
