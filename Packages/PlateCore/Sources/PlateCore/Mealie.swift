// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// A recipe in Mealie's list.
public struct MealieRecipeSummary: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let slug: String
  public let name: String
  public let description: String?
}

/// One page of Mealie's recipe list.
public struct MealieRecipePage: Decodable, Sendable {
  public let page: Int
  public let totalPages: Int
  public let items: [MealieRecipeSummary]

  private enum CodingKeys: String, CodingKey {
    case page, items
    case totalPages = "total_pages"
  }
}

/// A Mealie recipe with its nutrition. Mealie keeps nutrition as text, and as whatever the recipe's
/// author entered; by convention that's per serving.
public struct MealieRecipe: Decodable, Identifiable, Sendable {
  public let id: String
  public let slug: String
  public let name: String
  public let description: String?
  public let servings: Double?
  public let nutrition: Nutrition

  private enum CodingKeys: String, CodingKey {
    case id, slug, name, description, nutrition
    case servings = "recipeServings"
  }

  private struct RawNutrition: Decodable {
    let calories, proteinContent, carbohydrateContent, fatContent, saturatedFatContent: String?
    let transFatContent, fiberContent, sugarContent, sodiumContent, cholesterolContent: String?
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    id = try values.decode(String.self, forKey: .id)
    slug = try values.decode(String.self, forKey: .slug)
    name = try values.decodeIfPresent(String.self, forKey: .name) ?? slug
    description = try values.decodeIfPresent(String.self, forKey: .description)
    let count = try values.decodeIfPresent(Double.self, forKey: .servings)
    servings = count.flatMap { $0 > 0 ? $0 : nil }
    let raw = try values.decodeIfPresent(RawNutrition.self, forKey: .nutrition)
    let text: [(Nutrient, String?)] = [
      (.calories, raw?.calories), (.protein, raw?.proteinContent),
      (.carbohydrates, raw?.carbohydrateContent), (.fat, raw?.fatContent),
      (.saturatedFat, raw?.saturatedFatContent), (.transFat, raw?.transFatContent),
      (.fiber, raw?.fiberContent),
      (.sugar, raw?.sugarContent), (.sodium, raw?.sodiumContent),
      (.cholesterol, raw?.cholesterolContent),
    ]
    var amounts: [Nutrient: Double] = [:]
    for (nutrient, value) in text {
      amounts[nutrient] = value.flatMap { Nutrition.parse($0, as: nutrient) }
    }
    nutrition = Nutrition(amounts)
  }
}
