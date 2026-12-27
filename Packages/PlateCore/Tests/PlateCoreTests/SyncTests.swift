// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

@testable import PlateCore

/// Answers like plated does (crates/plated/src/db.rs), for saved foods only.
private actor FakeServer: Transport {
  private var foods: [String: (food: SavedFood?, seq: Int)] = [:]
  private var latest = 0
  private(set) var requests: [ServerRequest] = []
  /// Runs once, while the next request is on its way.
  private var interruption: (@Sendable @MainActor () -> Void)?

  func interrupt(_ action: @escaping @Sendable @MainActor () -> Void) { interruption = action }

  func store(_ food: SavedFood) {
    latest += 1
    foods[food.id.uuidString] = (food, latest)
  }

  func remove(_ id: UUID) {
    latest += 1
    foods[id.uuidString] = (nil, latest)
  }

  func food(_ id: UUID) -> SavedFood? { foods[id.uuidString]?.food }

  func forgetEverything() {
    foods = [:]
    latest = 0
  }

  func send(_ request: ServerRequest) async throws -> ServerAnswer {
    requests.append(request)
    let answer = try answer(request)
    if let action = interruption {
      interruption = nil
      await action()
    }
    return answer
  }

  private func answer(_ request: ServerRequest) throws -> ServerAnswer {
    let id = String(request.path.split(separator: "/").last!)
    switch request.method {
    case .get:
      var since = Int(request.query["since"]!)!
      if since > latest { since = 0 }
      // One at a time, to have more than one page.
      let next = foods.filter { $0.value.seq > since }.min { $0.value.seq < $1.value.seq }
      var changes = Changes(next: next?.value.seq ?? since, more: false)
      changes.more = changes.next < latest
      if let next {
        if let food = next.value.food {
          changes.foods = [food]
        } else {
          changes.deletedFoods = [UUID(uuidString: next.key)!]
        }
      }
      return ServerAnswer(status: 200, body: try PlateJSON.encoder().encode(changes))
    case .put:
      let food = try PlateJSON.decoder().decode(SavedFood.self, from: request.body!)
      if food.name.isEmpty { return ServerAnswer(status: 422) }
      if let known = foods[id] {
        guard let ours = known.food else { return ServerAnswer(status: 410) }
        if ours != food, ours.version >= food.version {
          return ServerAnswer(status: 409, body: try PlateJSON.encoder().encode(ours))
        }
      }
      store(food)
      return ServerAnswer(status: 200, body: request.body!)
    case .delete:
      remove(UUID(uuidString: id)!)
      return ServerAnswer(status: 204)
    }
  }
}

private struct Refusing: Transport {
  let status: Int
  func send(_ request: ServerRequest) async throws -> ServerAnswer { ServerAnswer(status: status) }
}

@MainActor
private final class Phone: LibraryHolder {
  var library = Library()
}

@MainActor
final class SyncTests: XCTestCase {
  private func food(_ name: String) -> SavedFood {
    SavedFood(name: name, nutrition: Nutrition([.calories: 80]))
  }

  func testTwoPhones() async throws {
    let server = FakeServer()
    let (mine, other) = (Phone(), Phone())
    let (toast, soup) = (food("Toast"), food("Soup"))
    mine.library.save(toast)
    mine.library.save(soup)
    try await Sync.run(mine, with: server)
    XCTAssertTrue(mine.library.pending.isEmpty)
    XCTAssertEqual(mine.library.cursor, 2)

    try await Sync.run(other, with: server)
    XCTAssertEqual(other.library.foods, mine.library.foods)

    other.library.delete(.food(soup.id))
    other.library.save(toast.edited { $0.name = "Rye toast" })
    try await Sync.run(other, with: server)
    try await Sync.run(mine, with: server)
    XCTAssertEqual(mine.library.foods.values.map(\.name), ["Rye toast"])
  }

  func testTheServersCopyWinsATie() async throws {
    let server = FakeServer()
    let phone = Phone()
    let toast = food("Toast")
    phone.library.save(toast)
    try await Sync.run(phone, with: server)
    await server.store(toast.edited { $0.name = "Theirs" })
    phone.library.save(toast.edited { $0.name = "Mine" })
    try await Sync.run(phone, with: server)
    XCTAssertEqual(phone.library.foods[toast.id]?.name, "Theirs")
    XCTAssertTrue(phone.library.pending.isEmpty)
  }

  func testDeletedOnTheServer() async throws {
    let server = FakeServer()
    let phone = Phone()
    let toast = food("Toast")
    phone.library.save(toast)
    try await Sync.run(phone, with: server)
    await server.remove(toast.id)
    phone.library.save(toast.edited { $0.name = "Mine" })
    try await Sync.run(phone, with: server)
    XCTAssertTrue(phone.library.foods.isEmpty)
    XCTAssertTrue(phone.library.pending.isEmpty)
  }

  func testChangesMadeWhileSending() async throws {
    let server = FakeServer()
    let phone = Phone()
    let toast = food("Toast")
    phone.library.save(toast)
    await server.interrupt {
      phone.library.save(toast.edited { $0.name = "Rye toast" })
    }
    try await Sync.run(phone, with: server)
    XCTAssertEqual(phone.library.foods[toast.id]?.name, "Rye toast")
    try await Sync.run(phone, with: server)
    var stored = await server.food(toast.id)
    XCTAssertEqual(stored?.name, "Rye toast")

    // The same, when the server's copy also won: the newest edit still isn't lost.
    let rye = phone.library.foods[toast.id]!
    await server.store(rye.edited { $0.name = "Theirs" })
    phone.library.save(rye.edited { $0.name = "Mine" })
    await server.interrupt {
      phone.library.save(phone.library.foods[toast.id]!.edited { $0.name = "Mine again" })
    }
    try await Sync.run(phone, with: server)
    try await Sync.run(phone, with: server)
    stored = await server.food(toast.id)
    XCTAssertEqual(stored?.name, "Mine again")
    XCTAssertTrue(phone.library.pending.isEmpty)
  }

  func testAServerThatLostEverything() async throws {
    let server = FakeServer()
    let phone = Phone()
    let toast = food("Toast")
    phone.library.save(toast)
    try await Sync.run(phone, with: server)
    await server.forgetEverything()
    try await Sync.run(phone, with: server)
    let stored = await server.food(toast.id)
    XCTAssertEqual(stored, toast)
    XCTAssertEqual(phone.library.foods[toast.id], toast)
  }

  func testRefusals() async throws {
    let server = FakeServer()
    let phone = Phone()
    let (bad, good) = (food(""), food("Toast"))
    phone.library.save(bad)
    phone.library.save(good)
    await XCTAssertThrows(ServerProblem.refused([""])) {
      try await Sync.run(phone, with: server)
    }
    XCTAssertEqual(phone.library.pending, [.food(bad.id)])
    let stored = await server.food(good.id)
    XCTAssertNotNil(stored)

    for (status, problem) in [
      (401, ServerProblem.tokenRefused), (404, .notFound), (500, .status(500)), (200, .unreadable),
    ] {
      await XCTAssertThrows(problem) {
        try await Sync.run(Phone(), with: Refusing(status: status))
      }
    }
  }

  private func XCTAssertThrows(
    _ expected: ServerProblem, line: UInt = #line, _ action: () async throws -> Void
  ) async {
    do {
      try await action()
      XCTFail("nothing was thrown", line: line)
    } catch {
      XCTAssertEqual(error as? ServerProblem, expected, line: line)
    }
  }

  func testWhatHealthHasToHear() {
    var library = Library()
    let entry = LogEntry(food("Toast"), date: Date(timeIntervalSince1970: 1000))
    library.save(entry)
    XCTAssertEqual(library.missingInHealth, [entry])
    library.healthHas(entry.version, of: entry.id)
    XCTAssertTrue(library.missingInHealth.isEmpty)
    library.save(entry.edited { $0.servings = 2 })
    XCTAssertEqual(library.missingInHealth.map(\.version), [2])
    library.delete(.entry(entry.id))
    XCTAssertEqual(library.deletedButInHealth, [entry.id])
    library.healthHas(nil, of: entry.id)
    XCTAssertTrue(library.deletedButInHealth.isEmpty)
  }

  func testFoodsLoggedLastComeFirst() {
    var library = Library()
    let foods = ["Apple", "bread", "Cheese"].map(food)
    foods.forEach { library.save($0) }
    library.save(LogEntry(foods[2], date: Date()))
    XCTAssertEqual(library.foods(matching: "").map(\.name), ["Cheese", "Apple", "bread"])
    XCTAssertEqual(library.foods(matching: "br").map(\.name), ["bread"])
  }

  func testStoringTheLibrary() throws {
    var library = Library()
    library.save(food("Toast"))
    library.save(LogEntry(food("Soup"), date: Date(timeIntervalSince1970: 1000)))
    library.healthHas(1, of: UUID())
    let data = try PlateJSON.encoder().encode(library)
    XCTAssertEqual(try PlateJSON.decoder().decode(Library.self, from: data), library)
  }

  func testMealie() async throws {
    struct Mealie: Transport {
      func send(_ request: ServerRequest) async throws -> ServerAnswer {
        switch request.path {
        case "api/recipes":
          let slug = request.query["search"]!
          return ServerAnswer(
            status: 200,
            body: Data(
              """
              {"page": 1, "total_pages": 1,
               "items": [{"id": "1", "slug": "\(slug)", "name": "Found"}]}
              """.utf8))
        case "api/recipes/toast":
          return ServerAnswer(
            status: 200, body: Data(#"{"id": "1", "slug": "toast", "name": "Toast"}"#.utf8))
        default: return ServerAnswer(status: 404)
        }
      }
    }
    let mealie = MealieClient(Mealie())
    let found = try await mealie.search("toast")
    XCTAssertEqual(found.map(\.slug), ["toast"])
    let recipe = try await mealie.recipe("toast")
    XCTAssertEqual(recipe.name, "Toast")
    await XCTAssertThrows(.notFound) { _ = try await mealie.recipe("soup") }
  }
}

final class DraftTests: XCTestCase {
  func testServings() {
    for (text, expected) in [
      ("1.5", 1.5), ("1,5", 1.5), (".5", 0.5), (" 2 ", 2), ("1/2", 0.5), ("1 1/2", 1.5),
    ] {
      XCTAssertEqual(Amount.servings(text), expected, text)
    }
    for text in ["", "0", "-1", "1/0", "two", "1001", "1 2", "1 cup"] {
      XCTAssertNil(Amount.servings(text), text)
    }
  }

  func testNutritionDraft() {
    let nutrition = Nutrition([.calories: 1234.5, .fat: 1.23456, .iron: 2])
    var draft = NutritionDraft(nutrition)
    XCTAssertEqual(draft[.calories], "1234.5")
    XCTAssertEqual(draft.nutrition, nutrition)

    draft[.fat] = ".5"
    draft[.iron] = " "
    draft[.sodium] = "1,2 g"
    XCTAssertEqual(draft.nutrition, Nutrition([.calories: 1234.5, .fat: 0.5, .sodium: 1200]))

    draft[.protein] = "some"
    XCTAssertFalse(draft.isReadable(.protein))
    XCTAssertTrue(draft.isReadable(.sugar))
    XCTAssertNil(draft.nutrition)
  }
}
