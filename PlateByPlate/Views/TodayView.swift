// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import PlateCore
import SwiftUI

/// A day's food and its totals. Today, until you pick another day.
struct TodayView: View {
  @Environment(AppModel.self) private var model
  /// Nil for today, so the app moves on by itself after midnight.
  @State private var pickedDay: Date?
  @State private var isLogging = false
  @State private var edited: LogEntry?

  private let headline: [Nutrient] = [.calories, .protein, .sodium]

  var body: some View {
    // Redrawn at midnight.
    TimelineView(.everyMinute) { context in
      content(day: pickedDay ?? context.date, now: context.date)
    }
  }

  private func content(day: Date, now: Date) -> some View {
    let entries = model.library.entries.values.on(day)
    return NavigationStack {
      List {
        Section {
          DayPicker(day: day, now: now) { pickedDay = $0 }
        }
        Section {
          ForEach(headline) { TotalRow(nutrient: $0, entries: entries) }
          NavigationLink("All nutrition") { AllNutritionView(day: day) }
        }
        Section {
          ForEach(entries) { entry in
            Button {
              edited = entry
            } label: {
              EntryRow(entry: entry)
            }
            .foregroundStyle(.primary)
          }
          .onDelete { offsets in
            for index in offsets { model.delete(.entry(entries[index].id)) }
          }
          if entries.isEmpty {
            Text("Nothing logged").foregroundStyle(.secondary)
          }
        } header: {
          Text("Food")
        } footer: {
          SyncStatus()
        }
      }
      .navigationTitle(title(day, now))
      .refreshable { await model.refresh() }
      .toolbar {
        Button("Log food", systemImage: "plus") { isLogging = true }
      }
      .sheet(isPresented: $isLogging) { LogFoodView(date: mealTime(day, now)) }
      .sheet(item: $edited) { entry in
        NavigationStack { EntryForm(entry: entry, isNew: false) { edited = nil } }
      }
    }
  }

  private func title(_ day: Date, _ now: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDate(day, inSameDayAs: now) { return "Today" }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(day, inSameDayAs: yesterday)
    {
      return "Yesterday"
    }
    return day.formatted(.dateTime.weekday(.wide).month().day())
  }

  /// Now, or the same time on another day.
  private func mealTime(_ day: Date, _ now: Date) -> Date {
    let calendar = Calendar.current
    let time = calendar.dateComponents([.hour, .minute], from: now)
    return calendar.date(
      bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
  }
}

private struct DayPicker: View {
  let day: Date
  let now: Date
  /// Nil for today.
  let pick: (Date?) -> Void

  private var isToday: Bool { Calendar.current.isDate(day, inSameDayAs: now) }

  var body: some View {
    HStack {
      Button("Previous day", systemImage: "chevron.left") { move(-1) }
      Spacer()
      DatePicker(
        "Day", selection: Binding(get: { day }, set: { select($0) }), in: ...now,
        displayedComponents: .date
      )
      .labelsHidden()
      Spacer()
      Button("Next day", systemImage: "chevron.right") { move(1) }
        .disabled(isToday)
    }
    .labelStyle(.iconOnly)
    // Or a tap anywhere in the row presses both.
    .buttonStyle(.borderless)
  }

  private func move(_ days: Int) {
    if let date = Calendar.current.date(byAdding: .day, value: days, to: day) { select(date) }
  }

  private func select(_ date: Date) {
    pick(Calendar.current.isDate(date, inSameDayAs: now) ? nil : date)
  }
}

/// A nutrient's total, and how many entries don't say how much they have.
struct TotalRow: View {
  let nutrient: Nutrient
  let entries: [LogEntry]

  var body: some View {
    let missing = entries.count(missing: nutrient)
    LabeledContent {
      Text(entries.total.format(nutrient) ?? "–")
        .font(.title3.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(.primary)
    } label: {
      Text(nutrient.title)
      if missing > 0 {
        Text(
          missing == entries.count
            ? "Not listed" : "Not listed for \(missing) of \(entries.count)")
      }
    }
  }
}

private struct EntryRow: View {
  let entry: LogEntry

  var body: some View {
    LabeledContent {
      Text(entry.total.format(.calories) ?? "–").monospacedDigit()
    } label: {
      Text(entry.name)
      Text(details)
    }
    .contentShape(.rect)
  }

  private var details: String {
    let time = entry.date.formatted(date: .omitted, time: .shortened)
    return entry.servings == 1
      ? time : "\(time) · \(Amount.write(entry.servings)) servings"
  }
}

/// Every nutrient any of the day's food lists.
private struct AllNutritionView: View {
  @Environment(AppModel.self) private var model
  let day: Date

  var body: some View {
    let entries = model.library.entries.values.on(day)
    let total = entries.total
    List {
      ForEach(Nutrient.allCases.filter { total[$0] != nil }) {
        TotalRow(nutrient: $0, entries: entries)
      }
    }
    .overlay {
      if total.isEmpty {
        ContentUnavailableView("Nothing logged", systemImage: "fork.knife")
      }
    }
    .navigationTitle("All nutrition")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct SyncStatus: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let problem = model.serverProblem {
        Label("Not synced. \(problem)", systemImage: "exclamationmark.triangle")
      } else if let date = model.lastSync {
        Text("Synced at \(date.formatted(date: .omitted, time: .shortened))")
      }
      if let problem = model.healthProblem {
        Label("Not saved to Apple Health. \(problem)", systemImage: "exclamationmark.triangle")
      }
    }
  }
}
