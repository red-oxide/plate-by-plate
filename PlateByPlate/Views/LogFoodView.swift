// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import PlateCore
import SwiftUI

/// Picks what to log: a saved food, a Mealie recipe, or something typed in.
struct LogFoodView: View {
  private enum Choice: Hashable {
    case food(SavedFood)
    case recipe(MealieRecipeSummary)
    case byHand(String)
  }

  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let date: Date

  @State private var search = ""
  @State private var recipes: [MealieRecipeSummary] = []
  @State private var recipeProblem: String?
  @State private var path: [Choice] = []

  var body: some View {
    let foods = model.library.foods(matching: search)
    NavigationStack(path: $path) {
      List {
        Section {
          NavigationLink(value: Choice.byHand(search)) {
            Label(
              search.isEmpty ? "Enter by hand" : "Enter “\(search)” by hand",
              systemImage: "square.and.pencil")
          }
        }
        if !foods.isEmpty {
          Section("Saved foods") {
            ForEach(foods) { food in
              NavigationLink(value: Choice.food(food)) { FoodRow(food: food) }
            }
          }
        }
        if model.settings.mealieAddress != nil {
          Section("Mealie recipes") {
            ForEach(recipes) { recipe in
              NavigationLink(value: Choice.recipe(recipe)) { Text(recipe.name) }
            }
            if let recipeProblem {
              Text(recipeProblem).foregroundStyle(.secondary)
            } else if recipes.isEmpty {
              Text("No recipes found").foregroundStyle(.secondary)
            }
          }
        }
      }
      .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
      .task(id: search) { await findRecipes() }
      .navigationTitle("Log food")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .navigationDestination(for: Choice.self) { choice in
        switch choice {
        case .food(let food):
          EntryForm(
            entry: LogEntry(food, date: date), isNew: true, serving: food.serving,
            done: { dismiss() })
        case .recipe(let recipe):
          RecipeForm(recipe: recipe, date: date) { dismiss() }
        case .byHand(let name):
          EntryForm(
            entry: LogEntry(date: date, name: name, nutrition: Nutrition()), isNew: true,
            done: { dismiss() })
        }
      }
    }
  }

  private func findRecipes() async {
    guard let mealie = model.mealie else { return }
    // Typing cancels it before it's asked.
    if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
    guard !Task.isCancelled else { return }
    do {
      let found = try await mealie.search(search.trimmingCharacters(in: .whitespaces))
      guard !Task.isCancelled else { return }
      recipes = found
      recipeProblem = nil
    } catch {
      guard !Task.isCancelled else { return }
      recipes = []
      recipeProblem = error.localizedDescription
    }
  }
}

/// Gets a recipe's nutrition, then logs it like anything else.
private struct RecipeForm: View {
  @Environment(AppModel.self) private var model
  let recipe: MealieRecipeSummary
  let date: Date
  let done: () -> Void

  @State private var entry: LogEntry?
  @State private var problem: String?

  var body: some View {
    if let entry {
      EntryForm(
        entry: entry, isNew: true,
        note: entry.nutrition.isEmpty
          ? "This recipe has no nutrition in Mealie. Enter what you know." : nil,
        done: done)
    } else if let problem {
      ContentUnavailableView(
        "Couldn't get the recipe", systemImage: "exclamationmark.triangle",
        description: Text(problem))
    } else {
      ProgressView()
        .task {
          do {
            guard let mealie = model.mealie else { throw ServerProblem.tokenRefused }
            entry = LogEntry(try await mealie.recipe(recipe.slug), date: date)
          } catch is CancellationError {
          } catch {
            problem = error.localizedDescription
          }
        }
    }
  }
}

/// Logs something new, or fixes what was logged.
struct EntryForm: View {
  @Environment(AppModel.self) private var model
  private let entry: LogEntry
  private let isNew: Bool
  private let serving: String?
  private let note: String?
  private let done: () -> Void

  @State private var name: String
  @State private var servings: String
  @State private var date: Date
  @State private var nutrition: NutritionDraft
  @State private var savesFood = false

  init(
    entry: LogEntry, isNew: Bool, serving: String? = nil, note: String? = nil,
    done: @escaping () -> Void
  ) {
    self.entry = entry
    self.isNew = isNew
    self.serving = serving
    self.note = note
    self.done = done
    _name = State(initialValue: entry.name)
    _servings = State(initialValue: Amount.write(entry.servings))
    _date = State(initialValue: entry.date)
    _nutrition = State(initialValue: NutritionDraft(entry.nutrition))
  }

  /// With what's typed, or nil while it can't be saved.
  private var typed: LogEntry? {
    guard let name = name.tidied, let servings = readServings, let nutrition = nutrition.nutrition
    else { return nil }
    return entry.edited {
      $0.name = name
      $0.servings = servings
      $0.date = date
      $0.nutrition = nutrition
    }
  }

  private var readServings: Double? {
    servings == Amount.write(entry.servings) ? entry.servings : Amount.servings(servings)
  }

  private var isByHand: Bool { isNew && entry.foodID == nil && entry.recipeSlug == nil }

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
        LabeledContent {
          TextField("Servings", text: $servings)
            .multilineTextAlignment(.trailing)
            // Not the decimal pad: it has no slash for "1/2".
            .keyboardType(.numbersAndPunctuation)
            .foregroundStyle(readServings == nil ? .red : .primary)
        } label: {
          Text("Servings")
          if let serving { Text(serving) }
        }
        DatePicker("Eaten", selection: $date)
      } footer: {
        if let note { Text(note) }
      }
      if let typed, typed.servings != 1 {
        Section("In all") {
          ForEach([Nutrient.calories, .protein, .sodium]) { nutrient in
            LabeledContent(nutrient.title, value: typed.total.format(nutrient) ?? "–")
          }
        }
      }
      NutritionFields(draft: $nutrition)
      if isByHand {
        Section {
          Toggle("Save to your foods too", isOn: $savesFood)
        }
      }
      if !isNew {
        Button("Delete", role: .destructive) {
          model.delete(.entry(entry.id))
          done()
        }
      }
    }
    .navigationTitle(isNew ? "Log food" : "Edit entry")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if !isNew {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { done() }
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(isNew ? "Log" : "Save") { save() }.disabled(typed == nil)
      }
    }
  }

  private func save() {
    guard let typed else { return }
    if isNew {
      var foodID = typed.foodID
      if savesFood {
        let food = SavedFood(name: typed.name, nutrition: typed.nutrition)
        model.save(food)
        foodID = food.id
      }
      // Its first version, whatever was typed on the way.
      model.save(
        LogEntry(
          id: entry.id, date: typed.date, name: typed.name, servings: typed.servings,
          nutrition: typed.nutrition, foodID: foodID, recipeSlug: typed.recipeSlug))
    } else if let current = model.library.entries[entry.id] {
      // Syncing can have brought a newer one meanwhile.
      model.save(
        current.edited {
          $0.name = typed.name
          $0.servings = typed.servings
          $0.date = typed.date
          $0.nutrition = typed.nutrition
        })
    }
    done()
  }
}

extension String {
  /// Without spaces around it, and no longer than the server takes; nil when there's nothing.
  var tidied: String? {
    let text = trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)
    return text.isEmpty ? nil : String(text)
  }
}
