// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import PlateCore

/// For looking at the app without logging anything: `--sample-data` fills it in, in debug builds
/// only, and keeps it out of the real log. `--screen foods` opens on another tab.
extension AppModel {
  static func launched() -> AppModel {
    #if DEBUG
      if CommandLine.arguments.contains("--sample-data") { return sample() }
    #endif
    return AppModel()
  }

  #if DEBUG
    static func sample() -> AppModel {
      let file = URL.temporaryDirectory.appending(path: "sample.json")
      try? FileManager.default.removeItem(at: file)
      let model = AppModel(file: file)
      let skyr = SavedFood(
        name: "Vanilla skyr", brand: "Icelandic Provisions", serving: "1 cup (170 g)",
        nutrition: Nutrition([
          .calories: 130, .protein: 17, .carbohydrates: 12, .fat: 2.5, .sodium: 60, .calcium: 190,
        ]), nicknames: ["usual yogurt"])
      let bread = SavedFood(
        name: "Rye bread", serving: "1 slice",
        nutrition: Nutrition([.calories: 83, .protein: 2.7, .fiber: 1.9, .sodium: 193, .iron: 0.9]))
      for food in [skyr, bread] { model.library.save(food) }
      let morning = Calendar.current.startOfDay(for: .now)
      func at(_ hour: Double) -> Date { morning.addingTimeInterval(hour * 3600) }
      model.library.save(LogEntry(skyr, servings: 1.5, date: at(7.5)))
      model.library.save(LogEntry(bread, servings: 2, date: at(8)))
      model.library.save(
        LogEntry(
          date: at(8.1), name: "Coffee", nutrition: Nutrition([.calories: 2, .caffeine: 95])))
      model.library.save(
        LogEntry(
          date: at(12.5), name: "Bean burritos", servings: 2,
          nutrition: Nutrition([.calories: 300, .protein: 13, .fiber: 9, .sodium: 630]),
          recipeSlug: "bean-burritos"))
      return model
    }
  #endif
}

extension RootView.Screen {
  static var launched: Self {
    #if DEBUG
      let arguments = CommandLine.arguments
      if let index = arguments.firstIndex(of: "--screen"), index + 1 < arguments.count {
        return Self(rawValue: arguments[index + 1]) ?? .today
      }
    #endif
    return .today
  }
}
