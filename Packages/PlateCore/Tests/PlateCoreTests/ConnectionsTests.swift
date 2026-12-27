// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

@testable import PlateCore

final class ConnectionsTests: XCTestCase {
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
