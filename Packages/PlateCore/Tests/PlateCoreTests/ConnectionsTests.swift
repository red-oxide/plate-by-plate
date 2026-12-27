// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

@testable import PlateCore

final class ConnectionsTests: XCTestCase {
  func testNutritionText() {
    XCTAssertEqual(Nutrition.parse("300 kcal", as: .calories), 300)
    XCTAssertEqual(Nutrition.parse("300", as: .calories), 300)
    XCTAssertEqual(Nutrition.parse("1,234 mg", as: .sodium), 1234)
    XCTAssertEqual(Nutrition.parse("1.2 g", as: .sodium)!, 1200, accuracy: 0.001)
    XCTAssertEqual(Nutrition.parse("0.3 g", as: .fat)!, 0.3, accuracy: 0.001)
    XCTAssertEqual(Nutrition.parse("1,5 g", as: .fat)!, 1.5, accuracy: 0.001)
    XCTAssertEqual(Nutrition.parse("33g", as: .protein), 33)
    XCTAssertEqual(Nutrition.parse("33 grams protein", as: .protein), 33)
    XCTAssertEqual(Nutrition.parse("418.4 kJ", as: .calories)!, 100, accuracy: 0.001)
    XCTAssertNil(Nutrition.parse("", as: .calories))
    XCTAssertNil(Nutrition.parse("unknown", as: .calories))
    XCTAssertNil(Nutrition.parse("12 cups", as: .protein))
  }

  func testNutritionTextWithDecimalCommas() {
    XCTAssertEqual(Nutrition.parse("0,125 g", as: .fat)!, 0.125, accuracy: 0.0001)
    XCTAssertEqual(Nutrition.parse("0,125 g", as: .sodium)!, 125, accuracy: 0.001)
    XCTAssertEqual(Nutrition.parse("12,345.6 mg", as: .sodium)!, 12345.6, accuracy: 0.001)
  }

  func testNutritionTextRangesAndFractions() {
    XCTAssertNil(Nutrition.parse("0.5-1 g", as: .sodium))
    XCTAssertNil(Nutrition.parse("10 – 12 g", as: .protein))
    XCTAssertNil(Nutrition.parse("1/2 g", as: .fat))
    XCTAssertEqual(Nutrition.parse("300 kcal - approx", as: .calories), 300)
    XCTAssertEqual(Nutrition.parse("300 (approx)", as: .calories), 300)
  }

  func testNutritionMicrograms() {
    XCTAssertEqual(Nutrition.parse("500 \u{00B5}g", as: .sodium)!, 0.5, accuracy: 0.0001)
    XCTAssertEqual(Nutrition.parse("500 \u{03BC}g", as: .sodium)!, 0.5, accuracy: 0.0001)
  }

  func testNutritionScales() {
    let nutrition = Nutrition([.calories: 300, .protein: 33, .fat: -1])
    XCTAssertNil(nutrition[.fat])
    XCTAssertEqual(nutrition.scaled(by: 1.5)[.calories], 450)
    XCTAssertEqual(nutrition.scaled(by: 1.5)[.protein], 49.5)
  }

  func testServerAddress() {
    XCTAssertEqual(
      ServerAddress.parse(" meals.example.com/ ")?.absoluteString, "https://meals.example.com")
    XCTAssertEqual(
      ServerAddress.parse("https://example.com:8443/gym/?a=1")?.absoluteString,
      "https://example.com:8443/gym")
    XCTAssertNil(ServerAddress.parse("http://meals.example.com"))
    XCTAssertNil(ServerAddress.parse("https://me:secret@example.com"))
    XCTAssertNil(ServerAddress.parse("not a host"))
    XCTAssertNil(ServerAddress.parse(""))
  }

  func testMealieRecipe() throws {
    let json = """
      {"id": "1", "slug": "burritos", "name": "Burritos", "description": "", "recipeServings": 12,
       "nutrition": {"calories": "300 kcal", "proteinContent": "33 g", "sodiumContent": "630 mg",
                     "fatContent": null}, "recipeIngredient": []}
      """
    let recipe = try JSONDecoder().decode(MealieRecipe.self, from: Data(json.utf8))
    XCTAssertEqual(recipe.servings, 12)
    XCTAssertEqual(
      recipe.nutrition, Nutrition([.calories: 300, .protein: 33, .sodium: 630]))
  }

  func testMealieRecipeWithoutNutrition() throws {
    let json =
      #"{"id": "1", "slug": "toast", "name": null, "recipeServings": 0, "nutrition": null}"#
    let recipe = try JSONDecoder().decode(MealieRecipe.self, from: Data(json.utf8))
    XCTAssertEqual(recipe.name, "toast")
    XCTAssertNil(recipe.servings)
    XCTAssertTrue(recipe.nutrition.isEmpty)
  }

  func testMealieList() throws {
    let json = """
      {"page": 1, "per_page": 50, "total": 1, "total_pages": 1, "next": null,
       "items": [{"id": "1", "slug": "toast", "name": "Toast", "description": null}]}
      """
    let page = try JSONDecoder().decode(MealieRecipePage.self, from: Data(json.utf8))
    XCTAssertEqual(page.totalPages, 1)
    XCTAssertEqual(page.items.map(\.name), ["Toast"])
  }
}
