// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import PlateCore
import SwiftUI

/// The foods you keep.
struct FoodsView: View {
  @Environment(AppModel.self) private var model
  @State private var search = ""
  @State private var edited: SavedFood?
  @State private var isAdding = false

  var body: some View {
    let foods = model.library.foods(matching: search)
    NavigationStack {
      List {
        ForEach(foods) { food in
          Button {
            edited = food
          } label: {
            FoodRow(food: food)
          }
          .foregroundStyle(.primary)
        }
        .onDelete { offsets in
          for index in offsets { model.delete(.food(foods[index].id)) }
        }
      }
      .overlay {
        if model.library.foods.isEmpty {
          ContentUnavailableView(
            "No saved foods", systemImage: "bookmark",
            description: Text("Save what you eat often, to log it with the same numbers."))
        } else if foods.isEmpty {
          ContentUnavailableView.search(text: search)
        }
      }
      .searchable(text: $search)
      .navigationTitle("Foods")
      .refreshable { await model.refresh() }
      .toolbar {
        Button("Add food", systemImage: "plus") { isAdding = true }
      }
      .sheet(isPresented: $isAdding) { FoodForm(food: nil) }
      .sheet(item: $edited) { FoodForm(food: $0) }
    }
  }
}

struct FoodRow: View {
  let food: SavedFood

  var body: some View {
    LabeledContent {
      Text(food.nutrition.format(.calories) ?? "–").monospacedDigit()
    } label: {
      Text(food.name)
      let details = [food.brand, food.serving].compactMap { $0 }
      if !details.isEmpty { Text(details.joined(separator: " · ")) }
    }
    .contentShape(.rect)
  }
}

/// Adds a food, or fixes one.
private struct FoodForm: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  private let food: SavedFood?

  @State private var name: String
  @State private var brand: String
  @State private var serving: String
  @State private var nicknames: String
  @State private var nutrition: NutritionDraft

  init(food: SavedFood?) {
    self.food = food
    _name = State(initialValue: food?.name ?? "")
    _brand = State(initialValue: food?.brand ?? "")
    _serving = State(initialValue: food?.serving ?? "")
    _nicknames = State(initialValue: food?.nicknames.joined(separator: ", ") ?? "")
    _nutrition = State(initialValue: NutritionDraft(food?.nutrition ?? Nutrition()))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $name)
          TextField("Brand (optional)", text: $brand)
          TextField("Serving, such as 1 cup (170 g)", text: $serving)
        }
        Section {
          TextField("Nicknames, separated by commas", text: $nicknames)
        } footer: {
          Text("An assistant knows it by these too, such as “usual yogurt”.")
        }
        NutritionFields(draft: $nutrition)
        if let food {
          Section {
            Button("Delete", role: .destructive) {
              model.delete(.food(food.id))
              dismiss()
            }
          } footer: {
            Text("What you've logged stays as it is, also when you change the numbers here.")
          }
        }
      }
      .navigationTitle(food == nil ? "New food" : "Edit food")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }
            .disabled(name.tidied == nil || nutrition.nutrition == nil)
        }
      }
    }
  }

  private func save() {
    guard let name = name.tidied, let nutrition = nutrition.nutrition else { return }
    // The server takes 20.
    let nicknames = Array(
      self.nicknames.split(separator: ",").compactMap { String($0).tidied }.prefix(20))
    if let food {
      // Syncing can have brought a newer one meanwhile, or deleted it.
      if let current = model.library.foods[food.id] {
        model.save(
          current.edited {
            $0.name = name
            $0.brand = brand.tidied
            $0.serving = serving.tidied
            $0.nicknames = nicknames
            $0.nutrition = nutrition
          })
      }
    } else {
      model.save(
        SavedFood(
          name: name, brand: brand.tidied, serving: serving.tidied, nutrition: nutrition,
          nicknames: nicknames))
    }
    dismiss()
  }
}
