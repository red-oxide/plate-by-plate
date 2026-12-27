// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

@testable import PlateCore

/// What the app and the server have to agree on. The server's tests read the same files.
final class ServerTests: XCTestCase {
  private func fixture(_ name: String) throws -> Data {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    return try Data(contentsOf: root.appendingPathComponent("fixtures/\(name)"))
  }

  func testNutrients() throws {
    let expected = try JSONDecoder().decode([String: String].self, from: fixture("nutrients.json"))
    let ours = Nutrient.allCases.map { ($0.rawValue, $0.unit.rawValue) }
    XCTAssertEqual(Dictionary(uniqueKeysWithValues: ours), expected)
  }

  func testNutritionText() throws {
    struct Case: Decodable {
      let text: String
      let nutrient: Nutrient
      let amount: Double?
    }
    for test in try JSONDecoder().decode([Case].self, from: fixture("nutrition-text.json")) {
      let amount = Nutrition.parse(test.text, as: test.nutrient)
      if let amount, let expected = test.amount {
        XCTAssertEqual(amount, expected, accuracy: 0.0001, test.text)
      } else {
        XCTAssertEqual(amount, test.amount, test.text)
      }
    }
  }

  func testChanges() throws {
    struct Changes: Decodable {
      let foods: [SavedFood]
      let entries: [LogEntry]
      let deletedFoods, deletedEntries: [UUID]
    }
    let changes = try PlateJSON.decoder().decode(Changes.self, from: fixture("changes.json"))
    XCTAssertEqual(changes.foods[0].nutrition[.calcium], 190)
    XCTAssertEqual(changes.foods[0].version, 2)
    XCTAssertEqual(changes.entries[0].foodID, changes.foods[0].id)
    XCTAssertEqual(changes.entries[0].total[.calories], 180)
    XCTAssertEqual(changes.entries[1].recipeSlug, "burritos")
    XCTAssertEqual(changes.deletedFoods.count, 1)
  }
}
