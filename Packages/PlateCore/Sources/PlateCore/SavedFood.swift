// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// A food you eat often enough to keep, so logging it again uses the same numbers.
public struct SavedFood: Codable, Hashable, Identifiable, Sendable {
  public let id: UUID
  public var name: String
  public var brand: String?
  /// What one serving is, as text: "1 cup (170 g)".
  public var serving: String?
  /// Per serving.
  public var nutrition: Nutrition
  /// Other names it goes by, such as "usual yogurt".
  public var nicknames: [String]
  /// Goes up by one with every edit, so the app and the server can tell which copy is newer.
  public private(set) var version: Int

  public init(
    id: UUID = UUID(), name: String, brand: String? = nil, serving: String? = nil,
    nutrition: Nutrition, nicknames: [String] = [], version: Int = 1
  ) {
    self.id = id
    self.name = name
    self.brand = brand
    self.serving = serving
    self.nutrition = nutrition
    self.nicknames = nicknames
    self.version = version
  }

  /// A changed copy, one version newer.
  public func edited(_ change: (inout SavedFood) -> Void) -> SavedFood {
    var copy = self
    change(&copy)
    copy.version = version + 1
    return copy
  }

  func renumbered(_ version: Int) -> SavedFood {
    var copy = self
    copy.version = version
    return copy
  }

  /// Whether every word of the search starts a word of the name, brand or a nickname, whatever
  /// the case and accents. An empty search matches everything.
  public func matches(_ search: String) -> Bool {
    let words = ([name, brand ?? ""] + nicknames).flatMap(Self.words)
    return Self.words(search).allSatisfy { wanted in
      words.contains { $0.hasPrefix(wanted) }
    }
  }

  private static func words(_ text: String) -> [String] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .split { !$0.isLetter && !$0.isNumber }
      .map(String.init)
  }
}
