// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Something you ate. It keeps its own copy of the name and nutrition, so correcting a saved food
/// or a recipe later doesn't change past days.
public struct LogEntry: Codable, Hashable, Identifiable, Sendable {
  public let id: UUID
  /// When it was eaten.
  public var date: Date
  public var name: String
  public var servings: Double
  /// Per serving, as it was when logged.
  public var nutrition: Nutrition
  /// The saved food it came from, if any.
  public var foodID: UUID?
  /// The slug of the Mealie recipe it came from, if any.
  public var recipeSlug: String?
  /// Goes up by one with every edit. Apple Health replaces an entry it already has with one of a
  /// higher version.
  public private(set) var version: Int

  public init(
    id: UUID = UUID(), date: Date, name: String, servings: Double = 1, nutrition: Nutrition,
    foodID: UUID? = nil, recipeSlug: String? = nil, version: Int = 1
  ) {
    self.id = id
    self.date = date
    self.name = name
    self.servings = servings
    self.nutrition = nutrition
    self.foodID = foodID
    self.recipeSlug = recipeSlug
    self.version = version
  }

  public init(_ food: SavedFood, servings: Double = 1, date: Date) {
    self.init(
      date: date, name: food.name, servings: servings, nutrition: food.nutrition, foodID: food.id)
  }

  public init(_ recipe: MealieRecipe, servings: Double = 1, date: Date) {
    self.init(
      date: date, name: recipe.name, servings: servings, nutrition: recipe.nutrition,
      recipeSlug: recipe.slug)
  }

  /// What was eaten in all: the nutrition times the servings.
  public var total: Nutrition { nutrition.scaled(by: servings) }

  /// A changed copy, one version newer.
  public func edited(_ change: (inout LogEntry) -> Void) -> LogEntry {
    var copy = self
    change(&copy)
    copy.version = version + 1
    return copy
  }

  func renumbered(_ version: Int) -> LogEntry {
    var copy = self
    copy.version = version
    return copy
  }
}

extension Sequence<LogEntry> {
  /// The entries eaten on the same day as a date, in the order they were eaten.
  public func on(_ day: Date, calendar: Calendar = .autoupdatingCurrent) -> [LogEntry] {
    filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
  }

  /// Everything eaten, added up.
  public var total: Nutrition { reduce(Nutrition()) { $0 + $1.total } }

  /// How many entries don't say how much of a nutrient they have, so the total may be short.
  public func count(missing nutrient: Nutrient) -> Int {
    reduce(0) { $0 + ($1.nutrition[nutrient] == nil ? 1 : 0) }
  }
}
