// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import PlateCore
import SwiftUI

/// Fields for a serving's nutrition: what's in the bold print of a label, and the rest folded away.
struct NutritionFields: View {
  @Binding var draft: NutritionDraft
  @State private var showsAll = false

  private static let main: [Nutrient] = [
    .calories, .fat, .saturatedFat, .cholesterol, .sodium, .carbohydrates, .fiber, .sugar, .protein,
  ]
  private static let others = Nutrient.allCases.filter { !main.contains($0) }

  var body: some View {
    Section {
      ForEach(Self.main) { field($0) }
      DisclosureGroup("More nutrients", isExpanded: $showsAll) {
        ForEach(Self.others) { field($0) }
      }
    } header: {
      Text("Per serving")
    } footer: {
      Text("Leave out what you don't know, rather than entering 0.")
    }
  }

  private func field(_ nutrient: Nutrient) -> some View {
    LabeledContent(nutrient.title) {
      HStack(spacing: 4) {
        TextField(
          nutrient.title,
          text: Binding(get: { draft[nutrient] }, set: { draft[nutrient] = $0 }),
          prompt: Text("–")
        )
        .multilineTextAlignment(.trailing)
        .keyboardType(.decimalPad)
        .foregroundStyle(draft.isReadable(nutrient) ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
        Text(nutrient.symbol)
          .foregroundStyle(.secondary)
          .frame(minWidth: 32, alignment: .leading)
      }
    }
  }
}
