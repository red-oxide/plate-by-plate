// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Nutrition while it's being typed.
public struct NutritionDraft: Equatable, Sendable {
  private let original: Nutrition
  private var text: [Nutrient: String]

  public init(_ nutrition: Nutrition = Nutrition()) {
    original = nutrition
    text = nutrition.amounts.mapValues(Amount.write)
  }

  /// What's typed for a nutrient; empty when it isn't known.
  public subscript(_ nutrient: Nutrient) -> String {
    get { text[nutrient] ?? "" }
    set { text[nutrient] = newValue }
  }

  /// The amount typed, or nil when there's none or it can't be read.
  public func amount(_ nutrient: Nutrient) -> Double? {
    let typed = self[nutrient].trimmingCharacters(in: .whitespaces)
    // Writing it out rounds it; don't lose digits nobody touched.
    if let amount = original[nutrient], typed == Amount.write(amount) { return amount }
    return Nutrition.parse(Amount.withLeadingZero(typed), as: nutrient)
  }

  public func isReadable(_ nutrient: Nutrient) -> Bool {
    self[nutrient].allSatisfy(\.isWhitespace) || amount(nutrient) != nil
  }

  /// All of it, or nil while any of it can't be read.
  public var nutrition: Nutrition? {
    guard Nutrient.allCases.allSatisfy(isReadable) else { return nil }
    var amounts: [Nutrient: Double] = [:]
    for nutrient in Nutrient.allCases { amounts[nutrient] = amount(nutrient) }
    return Nutrition(amounts)
  }
}

/// Plain amounts, as typed into a field.
public enum Amount {
  /// The most servings the server takes.
  static let mostServings = 1000.0

  /// "1.5", without grouping, so it can be read back.
  public static func write(_ amount: Double) -> String {
    amount.formatted(
      .number.grouping(.never).precision(.fractionLength(0...3))
        .locale(Locale(identifier: "en_US_POSIX")))
  }

  /// Reads servings: "1.5", "1,5", ".5", "1/2" or "1 1/2". Nil when it isn't an amount someone
  /// could eat.
  public static func servings(_ text: String) -> Double? {
    let text = withLeadingZero(text.trimmingCharacters(in: .whitespaces))
    var amount: Double?
    if let match = text.wholeMatch(of: #/(?:([0-9]+)\s+)?([0-9]+)\s*[/⁄]\s*([0-9]+)/#) {
      if let top = Double(match.2), let bottom = Double(match.3), bottom > 0 {
        amount = (match.1.flatMap { Double($0) } ?? 0) + top / bottom
      }
    } else if text.wholeMatch(of: #/[0-9][0-9.,]*/#) != nil {
      amount = Nutrition.number(text)
    }
    return amount.flatMap { $0 > 0 && $0 <= mostServings ? $0 : nil }
  }

  static func withLeadingZero(_ text: String) -> String {
    text.hasPrefix(".") || text.hasPrefix(",") ? "0" + text : text
  }
}
