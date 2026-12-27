// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// The nutrients a food can carry: everything Apple Health keeps, plus trans fat and added sugar,
/// which are on US labels but not in Health. The server has the same list.
public enum Nutrient: String, Codable, CaseIterable, Identifiable, Sendable {
  case calories, protein, carbohydrates, fiber, sugar
  case addedSugar
  case fat, saturatedFat, transFat, monounsaturatedFat, polyunsaturatedFat
  case cholesterol
  case sodium, potassium, calcium, iron, magnesium
  case phosphorus, zinc, copper, manganese, selenium
  case chromium, molybdenum, iodine, chloride
  case vitaminA, vitaminC, vitaminD, vitaminE, vitaminK
  case thiamin, riboflavin, niacin, pantothenicAcid, vitaminB6
  case biotin, folate, vitaminB12
  case caffeine, water

  /// What amounts are counted in.
  public enum Unit: String, Sendable {
    case kilocalories = "kcal"
    case grams = "g"
    case milligrams = "mg"
    case micrograms = "mcg"
    case milliliters = "mL"
  }

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .calories: "Calories"
    case .protein: "Protein"
    case .carbohydrates: "Carbs"
    case .fiber: "Fiber"
    case .sugar: "Sugar"
    case .addedSugar: "Added sugar"
    case .fat: "Fat"
    case .saturatedFat: "Saturated fat"
    case .transFat: "Trans fat"
    case .monounsaturatedFat: "Monounsaturated fat"
    case .polyunsaturatedFat: "Polyunsaturated fat"
    case .cholesterol: "Cholesterol"
    case .sodium: "Sodium"
    case .potassium: "Potassium"
    case .calcium: "Calcium"
    case .iron: "Iron"
    case .magnesium: "Magnesium"
    case .phosphorus: "Phosphorus"
    case .zinc: "Zinc"
    case .copper: "Copper"
    case .manganese: "Manganese"
    case .selenium: "Selenium"
    case .chromium: "Chromium"
    case .molybdenum: "Molybdenum"
    case .iodine: "Iodine"
    case .chloride: "Chloride"
    case .vitaminA: "Vitamin A"
    case .vitaminC: "Vitamin C"
    case .vitaminD: "Vitamin D"
    case .vitaminE: "Vitamin E"
    case .vitaminK: "Vitamin K"
    case .thiamin: "Thiamin (B1)"
    case .riboflavin: "Riboflavin (B2)"
    case .niacin: "Niacin (B3)"
    case .pantothenicAcid: "Pantothenic acid (B5)"
    case .vitaminB6: "Vitamin B6"
    case .biotin: "Biotin (B7)"
    case .folate: "Folate (B9)"
    case .vitaminB12: "Vitamin B12"
    case .caffeine: "Caffeine"
    case .water: "Water"
    }
  }

  public var unit: Unit {
    switch self {
    case .calories: .kilocalories
    case .selenium, .chromium, .molybdenum, .iodine, .vitaminA, .vitaminD, .vitaminK, .biotin,
      .folate, .vitaminB12:
      .micrograms
    case .water: .milliliters
    case .protein, .carbohydrates, .fiber, .sugar, .addedSugar, .fat, .saturatedFat, .transFat,
      .monounsaturatedFat, .polyunsaturatedFat:
      .grams
    default: .milligrams
    }
  }

  /// The unit as shown: calories are "cal" to everyone but the label's small print.
  public var symbol: String { self == .calories ? "cal" : unit.rawValue }
}

/// What's in one serving, or in several once scaled. Nutrients nobody entered are missing, not
/// zero.
///
/// In JSON it's an object of amounts by nutrient, `{"calories": 300, "protein": 33}`. Names this
/// version doesn't know are skipped, so a newer server can send more.
public struct Nutrition: Hashable, Codable, Sendable {
  public private(set) var amounts: [Nutrient: Double]

  public init(_ amounts: [Nutrient: Double] = [:]) {
    self.amounts = amounts.filter { $0.value.isFinite && $0.value >= 0 }
  }

  public init(from decoder: any Decoder) throws {
    // By string: a dictionary keyed by an enum is coded as an array.
    let raw = try [String: Double](from: decoder)
    var amounts: [Nutrient: Double] = [:]
    for (name, amount) in raw {
      if let nutrient = Nutrient(rawValue: name) { amounts[nutrient] = amount }
    }
    self.init(amounts)
  }

  public func encode(to encoder: any Encoder) throws {
    try Dictionary(uniqueKeysWithValues: amounts.map { ($0.key.rawValue, $0.value) })
      .encode(to: encoder)
  }

  public subscript(_ nutrient: Nutrient) -> Double? { amounts[nutrient] }

  public var isEmpty: Bool { amounts.isEmpty }

  public func scaled(by servings: Double) -> Nutrition {
    Nutrition(amounts.mapValues { $0 * servings })
  }

  /// Both together. A nutrient only one of them has is kept as it is.
  public static func + (left: Nutrition, right: Nutrition) -> Nutrition {
    Nutrition(left.amounts.merging(right.amounts, uniquingKeysWith: +))
  }

  /// "300 cal", "1.5 g", or nil when it's not known.
  public func format(_ nutrient: Nutrient, locale: Locale = .autoupdatingCurrent) -> String? {
    guard let amount = amounts[nutrient] else { return nil }
    // Vitamins come in small amounts: 1.7 mg, 0.05 mg.
    let small = nutrient.unit == .kilocalories || nutrient.unit == .milliliters ? 0 : 1
    let digits = amount >= 10 ? 0 : amount >= 1 ? small : small * 2
    let number = amount.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    return "\(number) \(nutrient.symbol)"
  }

  /// Reads an amount typed as text, as recipe sites and Mealie store them: "300 kcal",
  /// "1,234 mg", "0.5 g", "1,5 g" or just "300". A unit in the text wins; without one it's the
  /// nutrient's own. Nil when there's no number, a unit that doesn't fit, or a range, fraction or
  /// percentage ("10-12 g", "1/2 g", "10% DV"), where the first number alone would be wrong.
  ///
  /// The server reads Mealie the same way; fixtures/nutrition-text.json tests both.
  public static func parse(_ text: String, as nutrient: Nutrient) -> Double? {
    let pattern = #/^[~≈<]?\s*(?<number>\d[\d.,]*)\s*(?<unit>[a-zµμ]*)(?<rest>.*)/#
      .dotMatchesNewlines()
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard
      let match = trimmed.firstMatch(of: pattern),
      !match.unit.isEmpty || !isNotAnAmount(match.rest),
      let value = number(String(match.number))
    else { return nil }
    let unit = String(match.unit)
    return unit.isEmpty ? value : convert(value, from: unit, to: nutrient.unit)
  }

  private static func isNotAnAmount(_ rest: Substring) -> Bool {
    rest.first.map { "-–—/⁄%".contains($0) || $0.isNumber } ?? false
  }

  private static func convert(_ value: Double, from unit: String, to wanted: Nutrient.Unit)
    -> Double?
  {
    switch wanted {
    case .kilocalories:
      switch unit {
      case "kj", "kilojoules": value / 4.184
      case "cal", "cals", "kcal", "kcals", "calories", "calorie", "kilocalories": value
      default: nil
      }
    case .milliliters:
      switch unit {
      case "ml", "milliliter", "milliliters": value
      case "l", "liter", "liters": value * 1000
      default: nil
      }
    case .grams: micrograms(value, unit: unit).map { $0 / 1_000_000 }
    case .milligrams: micrograms(value, unit: unit).map { $0 / 1000 }
    case .micrograms: micrograms(value, unit: unit)
    }
  }

  private static func micrograms(_ value: Double, unit: String) -> Double? {
    switch unit {
    case "g", "gram", "grams": value * 1_000_000
    case "mg", "milligram", "milligrams": value * 1000
    // Micro has two code points that look the same.
    case "mcg", "ug", "\u{00B5}g", "\u{03BC}g": value
    default: nil
    }
  }

  /// "1,234" is a thousand and some; "1,5" is one and a half, and "0,125" an eighth.
  private static func number(_ text: String) -> Double? {
    var digits = text
    while let last = digits.last, !last.isNumber { digits.removeLast() }
    if digits.wholeMatch(of: #/[1-9]\d{0,2}(,\d{3})+(\.\d+)?/#) != nil {
      digits = digits.replacingOccurrences(of: ",", with: "")
    } else {
      digits = digits.replacingOccurrences(of: ",", with: ".")
    }
    return Double(digits)
  }
}
