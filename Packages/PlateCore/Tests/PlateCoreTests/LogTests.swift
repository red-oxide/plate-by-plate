// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

@testable import PlateCore

final class LogTests: XCTestCase {
  private let yogurt = SavedFood(
    name: "Skyr, Vanilla", brand: "Café Dairy", serving: "1 cup (170 g)",
    nutrition: Nutrition([.calories: 120, .protein: 17]), nicknames: ["usual yogurt"])

  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar
  }

  private func date(_ text: String) throws -> Date {
    try XCTUnwrap(ISO8601DateFormatter().date(from: text))
  }

  func testSearch() {
    for search in ["", "skyr", "VANILLA sk", "cafe", "usual yog", "yogurt vanilla"] {
      XCTAssertTrue(yogurt.matches(search), search)
    }
    for search in ["ogurt", "skyr strawberry", "170"] {
      XCTAssertFalse(yogurt.matches(search), search)
    }
  }

  func testCorrectingAFoodLeavesTheLogAlone() throws {
    let entry = LogEntry(yogurt, servings: 1.5, date: try date("2026-12-27T13:00:00Z"))
    let corrected = yogurt.edited { $0.nutrition = Nutrition([.calories: 150]) }
    XCTAssertEqual(corrected.id, yogurt.id)
    XCTAssertEqual(corrected.version, 2)
    XCTAssertEqual(entry.foodID, yogurt.id)
    XCTAssertEqual(entry.total, Nutrition([.calories: 180, .protein: 25.5]))
  }

  func testEditingAnEntry() throws {
    let entry = LogEntry(yogurt, date: try date("2026-12-27T13:00:00Z"))
    let edited = entry.edited { $0.servings = 2 }
    XCTAssertEqual(edited.id, entry.id)
    XCTAssertEqual(edited.version, 2)
    XCTAssertEqual(edited.total[.calories], 240)
  }

  func testLoggingARecipe() throws {
    let json = #"{"id": "1", "slug": "toast", "name": "Toast", "nutrition": {"calories": "80"}}"#
    let recipe = try JSONDecoder().decode(MealieRecipe.self, from: Data(json.utf8))
    let entry = LogEntry(recipe, servings: 2, date: try date("2026-12-27T13:00:00Z"))
    XCTAssertEqual(entry.recipeSlug, "toast")
    XCTAssertNil(entry.foodID)
    XCTAssertEqual(entry.total[.calories], 160)
  }

  func testDayTotals() throws {
    // 11 p.m. on the 27th and 1 a.m. on the 28th in New York are both the 28th in UTC.
    let late = LogEntry(
      date: try date("2026-12-28T04:00:00Z"), name: "Crackers",
      nutrition: Nutrition([.calories: 100, .sodium: 200]))
    let breakfast = LogEntry(yogurt, date: try date("2026-12-27T13:00:00Z"))
    let nextDay = LogEntry(yogurt, date: try date("2026-12-28T06:00:00Z"))
    let today = [late, nextDay, breakfast].on(breakfast.date, calendar: calendar)
    XCTAssertEqual(today, [breakfast, late])
    XCTAssertEqual(today.total, Nutrition([.calories: 220, .protein: 17, .sodium: 200]))
    XCTAssertEqual(today.count(missing: .sodium), 1)
    XCTAssertEqual(today.count(missing: .calories), 0)
    XCTAssertTrue([LogEntry]().total.isEmpty)
  }

  func testFormatting() {
    let nutrition = Nutrition([
      .calories: 1234.4, .fat: 1.25, .protein: 25.5, .sodium: 0.4, .copper: 0.05,
    ])
    let english = Locale(identifier: "en_US")
    XCTAssertEqual(nutrition.format(.calories, locale: english), "1,234 cal")
    XCTAssertEqual(nutrition.format(.fat, locale: english), "1.2 g")
    XCTAssertEqual(nutrition.format(.sodium, locale: english), "0.4 mg")
    XCTAssertEqual(nutrition.format(.copper, locale: english), "0.05 mg")
    XCTAssertNil(nutrition.format(.sugar, locale: english))
  }

  func testJSON() throws {
    let entry = LogEntry(yogurt, date: try date("2026-12-27T13:00:00Z"))
    let encoded = try PlateJSON.encoder().encode(entry)
    XCTAssertEqual(try PlateJSON.decoder().decode(LogEntry.self, from: encoded), entry)
    let food = try PlateJSON.encoder().encode(yogurt)
    XCTAssertEqual(try PlateJSON.decoder().decode(SavedFood.self, from: food), yogurt)

    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    XCTAssertEqual(object["date"] as? String, "2026-12-27T13:00:00Z")
    XCTAssertEqual(object["nutrition"] as? [String: Double], ["calories": 120, "protein": 17])
  }

  func testJSONSkipsNutrientsItDoesNotKnow() throws {
    let json = #"{"calories": 300, "ketchup": 95, "fat": -1}"#
    XCTAssertEqual(
      try PlateJSON.decoder().decode(Nutrition.self, from: Data(json.utf8)),
      Nutrition([.calories: 300]))
  }
}
