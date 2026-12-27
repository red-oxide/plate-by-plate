// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Everything the phone keeps: saved foods, the log, and what the server and Apple Health still
/// have to hear about.
public struct Library: Codable, Equatable, Sendable {
  public enum Item: Codable, Hashable, Sendable {
    case food(UUID)
    case entry(UUID)
  }

  public internal(set) var foods: [UUID: SavedFood] = [:]
  public internal(set) var entries: [UUID: LogEntry] = [:]
  /// Changed here since the server last heard. One that's in neither list above was deleted.
  public internal(set) var pending: Set<Item> = []
  /// How far into the server's changes this is.
  public internal(set) var cursor = 0
  /// The version of each entry Apple Health has.
  public private(set) var inHealth: [UUID: Int] = [:]

  public init() {}

  /// Adds one, or replaces it with an edited copy.
  public mutating func save(_ food: SavedFood) {
    foods[food.id] = food
    pending.insert(.food(food.id))
  }

  /// Adds one, or replaces it with an edited copy.
  public mutating func save(_ entry: LogEntry) {
    entries[entry.id] = entry
    pending.insert(.entry(entry.id))
  }

  public mutating func delete(_ item: Item) {
    switch item {
    case .food(let id): foods[id] = nil
    case .entry(let id): entries[id] = nil
    }
    pending.insert(item)
  }

  /// For another server, or one restored from a backup: tells it everything, and asks for
  /// everything.
  public mutating func startOver() {
    cursor = 0
    pending.formUnion(foods.keys.map(Item.food))
    pending.formUnion(entries.keys.map(Item.entry))
  }

  /// Takes in a page of the server's changes. What was changed here meanwhile stays: sending it
  /// settles which one wins.
  mutating func apply(_ changes: Changes) {
    for food in changes.foods where !pending.contains(.food(food.id)) { foods[food.id] = food }
    for entry in changes.entries where !pending.contains(.entry(entry.id)) {
      entries[entry.id] = entry
    }
    for id in changes.deletedFoods where !pending.contains(.food(id)) { foods[id] = nil }
    for id in changes.deletedEntries where !pending.contains(.entry(id)) { entries[id] = nil }
    cursor = changes.next
  }

  /// Saved foods that match a search, the ones logged last first and then by name.
  public func foods(matching search: String) -> [SavedFood] {
    var used: [UUID: Date] = [:]
    for entry in entries.values {
      if let id = entry.foodID { used[id] = max(entry.date, used[id] ?? .distantPast) }
    }
    return foods.values.filter { $0.matches(search) }.sorted {
      let (left, right) = (used[$0.id] ?? .distantPast, used[$1.id] ?? .distantPast)
      return left == right
        ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : left > right
    }
  }

  /// Entries Apple Health doesn't have, or has an older version of, oldest first.
  public var missingInHealth: [LogEntry] {
    entries.values.filter { inHealth[$0.id] != $0.version }.sorted { $0.date < $1.date }
  }

  /// Entries Apple Health has that were deleted.
  public var deletedButInHealth: [UUID] {
    inHealth.keys.filter { entries[$0] == nil }
  }

  /// Notes which version Apple Health has now; nil for none.
  public mutating func healthHas(_ version: Int?, of id: UUID) {
    inHealth[id] = version
  }
}
