// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import HealthKit
import PlateCore

/// Writes the log to Apple Health, each entry as a food with its nutrients. It reads nothing.
struct HealthKitService: Sendable {
  private let store = HKHealthStore()

  static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

  func requestAuthorization() async throws {
    // For the nutrients alone: asking for the food type itself isn't allowed.
    let types = Set(Nutrient.allCases.compactMap { $0.healthType }) as Set<HKSampleType>
    try await store.requestAuthorization(toShare: types, read: [])
  }

  /// Nutrients the person lets the app write.
  private var allowed: [(nutrient: Nutrient, type: HKQuantityType)] {
    Nutrient.allCases.compactMap { nutrient in
      guard let type = nutrient.healthType,
        store.authorizationStatus(for: type) == .sharingAuthorized
      else { return nil }
      return (nutrient, type)
    }
  }

  var canWrite: Bool { !allowed.isEmpty }

  func save(_ entry: LogEntry) async throws {
    let total = entry.total
    let samples = allowed.compactMap { nutrient, type -> HKQuantitySample? in
      guard let amount = total[nutrient] else { return nil }
      return HKQuantitySample(
        type: type, quantity: HKQuantity(unit: nutrient.unit.healthUnit, doubleValue: amount),
        start: entry.date, end: entry.date,
        metadata: metadata(entry, "\(entry.id)-\(nutrient.rawValue)"))
    }
    guard !samples.isEmpty else { return }
    let food = HKCorrelation(
      type: HKCorrelationType(.food), start: entry.date, end: entry.date, objects: Set(samples),
      metadata: metadata(entry, entry.id.uuidString))
    try await store.save(food)
  }

  /// The sync identifier keeps an entry from being there twice, such as when the app was deleted
  /// and installed again. Health calls the food by its food type.
  private func metadata(_ entry: LogEntry, _ identifier: String) -> [String: Any] {
    [
      HKMetadataKeyFoodType: entry.name,
      HKMetadataKeyExternalUUID: entry.id.uuidString,
      HKMetadataKeySyncIdentifier: identifier,
      HKMetadataKeySyncVersion: entry.version,
    ]
  }

  /// Deletes an entry's food and nutrients. Only what this app wrote can be.
  func delete(_ id: UUID) async throws {
    let predicate = HKQuery.predicateForObjects(
      withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString])
    // Deleting the food leaves its nutrients, and those are what counts.
    _ = try? await store.deleteObjects(of: HKCorrelationType(.food), predicate: predicate)
    for (_, type) in allowed {
      _ = try await store.deleteObjects(of: type, predicate: predicate)
    }
  }
}

extension Nutrient {
  /// Nil for the two Apple Health has no place for.
  fileprivate var healthType: HKQuantityType? {
    healthIdentifier.map { HKQuantityType($0) }
  }

  private var healthIdentifier: HKQuantityTypeIdentifier? {
    switch self {
    case .calories: .dietaryEnergyConsumed
    case .protein: .dietaryProtein
    case .carbohydrates: .dietaryCarbohydrates
    case .fiber: .dietaryFiber
    case .sugar: .dietarySugar
    case .addedSugar, .transFat: nil
    case .fat: .dietaryFatTotal
    case .saturatedFat: .dietaryFatSaturated
    case .monounsaturatedFat: .dietaryFatMonounsaturated
    case .polyunsaturatedFat: .dietaryFatPolyunsaturated
    case .cholesterol: .dietaryCholesterol
    case .sodium: .dietarySodium
    case .potassium: .dietaryPotassium
    case .calcium: .dietaryCalcium
    case .iron: .dietaryIron
    case .magnesium: .dietaryMagnesium
    case .phosphorus: .dietaryPhosphorus
    case .zinc: .dietaryZinc
    case .copper: .dietaryCopper
    case .manganese: .dietaryManganese
    case .selenium: .dietarySelenium
    case .chromium: .dietaryChromium
    case .molybdenum: .dietaryMolybdenum
    case .iodine: .dietaryIodine
    case .chloride: .dietaryChloride
    case .vitaminA: .dietaryVitaminA
    case .vitaminC: .dietaryVitaminC
    case .vitaminD: .dietaryVitaminD
    case .vitaminE: .dietaryVitaminE
    case .vitaminK: .dietaryVitaminK
    case .thiamin: .dietaryThiamin
    case .riboflavin: .dietaryRiboflavin
    case .niacin: .dietaryNiacin
    case .pantothenicAcid: .dietaryPantothenicAcid
    case .vitaminB6: .dietaryVitaminB6
    case .biotin: .dietaryBiotin
    case .folate: .dietaryFolate
    case .vitaminB12: .dietaryVitaminB12
    case .caffeine: .dietaryCaffeine
    case .water: .dietaryWater
    }
  }
}

extension Nutrient.Unit {
  fileprivate var healthUnit: HKUnit {
    switch self {
    case .kilocalories: .kilocalorie()
    case .grams: .gram()
    case .milligrams: .gramUnit(with: .milli)
    case .micrograms: .gramUnit(with: .micro)
    case .milliliters: .literUnit(with: .milli)
    }
  }
}
