// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// The nutrients a meal can carry. Energy is in kilocalories, sodium and cholesterol in
/// milligrams, the rest in grams.
public enum Nutrient: String, Codable, CaseIterable, Identifiable, Sendable {
  case calories, protein, carbohydrates, fat, saturatedFat, fiber, sugar, sodium, cholesterol

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .calories: "Calories"
    case .protein: "Protein"
    case .carbohydrates: "Carbs"
    case .fat: "Fat"
    case .saturatedFat: "Saturated fat"
    case .fiber: "Fiber"
    case .sugar: "Sugar"
    case .sodium: "Sodium"
    case .cholesterol: "Cholesterol"
    }
  }

  public var symbol: String {
    switch self {
    case .calories: "cal"
    case .sodium, .cholesterol: "mg"
    default: "g"
    }
  }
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
    let digits = nutrient.symbol == "g" && amount < 10 ? 1 : 0
    let number = amount.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    return "\(number) \(nutrient.symbol)"
  }

  /// Reads an amount typed as text, as recipe sites and Mealie store them: "300 kcal",
  /// "1,234 mg", "0.5 g", "1,5 g" or just "300". A unit in the text wins; without one it's the
  /// nutrient's own. Nil when there's no number, a unit that doesn't fit, or a range or fraction
  /// ("10-12 g", "1/2 g"), where the first number alone would be wrong.
  public static func parse(_ text: String, as nutrient: Nutrient) -> Double? {
    let pattern = #/^[~≈<]?\s*(?<number>\d[\d.,]*)\s*(?<unit>[a-zµμ]*)(?<rest>.*)/#
      .dotMatchesNewlines()
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard
      let match = trimmed.firstMatch(of: pattern),
      !match.unit.isEmpty || !isRangeOrFraction(match.rest),
      let value = number(String(match.number))
    else { return nil }
    // Micro has two code points that look the same.
    let unit = String(match.unit).replacingOccurrences(of: "μ", with: "µ")
    switch nutrient {
    case .calories:
      switch unit {
      case "kj", "kilojoules": return value / 4.184
      case "", "cal", "cals", "kcal", "kcals", "calories", "calorie", "kilocalories": return value
      default: return nil
      }
    case .sodium, .cholesterol:
      return milligrams(value, unit: unit.isEmpty ? "mg" : unit)
    default:
      return milligrams(value, unit: unit.isEmpty ? "g" : unit).map { $0 / 1000 }
    }
  }

  private static func isRangeOrFraction(_ rest: Substring) -> Bool {
    rest.first.map { "-–—/⁄".contains($0) || $0.isNumber } ?? false
  }

  private static func milligrams(_ value: Double, unit: String) -> Double? {
    switch unit {
    case "g", "gram", "grams": value * 1000
    case "mg", "milligram", "milligrams": value
    case "mcg", "µg", "ug": value / 1000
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
