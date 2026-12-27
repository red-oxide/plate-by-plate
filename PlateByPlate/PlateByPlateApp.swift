// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import PlateCore
import SwiftUI

@main
struct PlateByPlateApp: App {
  var body: some Scene {
    WindowGroup {
      TodayView(entries: [])
    }
  }
}

/// Today's food and its totals. Nothing can be logged yet.
struct TodayView: View {
  let entries: [LogEntry]

  private let headline: [Nutrient] = [.calories, .protein, .sodium]

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(headline) { nutrient in
            LabeledContent(nutrient.title, value: entries.total.format(nutrient) ?? "–")
          }
        }
        Section {
          ForEach(entries) { entry in
            LabeledContent(entry.name, value: entry.total.format(.calories) ?? "–")
          }
        }
      }
      .overlay {
        if entries.isEmpty {
          ContentUnavailableView("Nothing logged yet", systemImage: "fork.knife")
        }
      }
      .navigationTitle("Today")
    }
  }
}

#Preview {
  TodayView(entries: [])
}
