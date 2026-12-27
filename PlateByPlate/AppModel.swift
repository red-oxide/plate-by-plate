// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import BackgroundTasks
import Foundation
import Observation
import PlateCore

@MainActor
@Observable
final class AppModel: LibraryHolder {
  struct Settings: Codable, Equatable {
    var serverAddress: URL?
    var mealieAddress: URL?
    var savesToHealth = false
  }

  private struct Stored: Codable {
    var library = Library()
    var settings = Settings()
  }

  static let refreshTask = "org.red-oxide.plate-by-plate.refresh"

  var library = Library() {
    didSet { if library != oldValue { saveSoon() } }
  }
  private(set) var settings = Settings()
  /// Why the last sync, or saving to Health, didn't work.
  private(set) var serverProblem: String?
  private(set) var healthProblem: String?
  private(set) var lastSync: Date?
  /// Something the person has to know right away.
  var alert: String?

  private let health = HealthKitService()
  private let file: URL
  /// Off when the file couldn't be read, so it isn't written over.
  private var canSave = false
  private var saving: Task<Void, Never>?
  private var refreshing: Task<Void, Never>?
  private var refreshAgain = false

  init(file: URL = .applicationSupportDirectory.appending(path: "library.json")) {
    self.file = file
    load()
  }

  // MARK: Storage

  private func load() {
    do {
      let stored = try PlateJSON.decoder().decode(Stored.self, from: Data(contentsOf: file))
      canSave = true
      settings = stored.settings
      library = stored.library
    } catch CocoaError.fileReadNoSuchFile {
      canSave = true
    } catch {
      alert =
        "Your food log couldn't be read, so nothing will be saved: "
        + error.localizedDescription
    }
  }

  /// Syncing changes a lot at once.
  private func saveSoon() {
    guard saving == nil else { return }
    saving = Task {
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { saveNow() }
    }
  }

  func saveNow() {
    saving?.cancel()
    saving = nil
    guard canSave else { return }
    do {
      let data = try PlateJSON.encoder().encode(Stored(library: library, settings: settings))
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      alert = "Your food log couldn't be saved: \(error.localizedDescription)"
    }
  }

  // MARK: Changes

  func save(_ entry: LogEntry) {
    library.save(entry)
    changed()
  }

  func save(_ food: SavedFood) {
    library.save(food)
    changed()
  }

  func delete(_ item: Library.Item) {
    library.delete(item)
    changed()
  }

  private func changed() {
    saveNow()
    Task { await refresh() }
  }

  // MARK: Servers

  var mealie: MealieClient? {
    guard let address = settings.mealieAddress, let token = Keychain.mealie.token else {
      return nil
    }
    return MealieClient(WebTransport(address: address, token: token))
  }

  /// Checks that the server answers before keeping it. Throws what's wrong.
  func connect(to address: URL, token: String) async throws {
    let answer = try await WebTransport(address: address, token: token)
      .send(ServerRequest(.get, "api/v1/changes", query: ["since": "0"]))
    try check(answer)
    try keep(token, in: .server)
    if settings.serverAddress != address {
      settings.serverAddress = address
      library.startOver()
    }
    changed()
  }

  func connectMealie(to address: URL, token: String) async throws {
    _ = try await MealieClient(WebTransport(address: address, token: token)).search("")
    try keep(token, in: .mealie)
    settings.mealieAddress = address
    saveNow()
  }

  private func check(_ answer: ServerAnswer) throws {
    switch answer.status {
    case 200: return
    case 401, 403: throw ServerProblem.tokenRefused
    case 404: throw ServerProblem.notFound
    default: throw ServerProblem.status(answer.status)
    }
  }

  private func keep(_ token: String, in keychain: Keychain) throws {
    if !keychain.store(token) { throw CocoaError(.fileWriteUnknown) }
  }

  func disconnect() {
    Keychain.server.store(nil)
    settings.serverAddress = nil
    serverProblem = nil
    lastSync = nil
    saveNow()
  }

  func disconnectMealie() {
    Keychain.mealie.store(nil)
    settings.mealieAddress = nil
    saveNow()
  }

  // MARK: Apple Health

  func setSavesToHealth(_ on: Bool) async {
    settings.savesToHealth = on
    healthProblem = nil
    if on {
      do {
        try await health.requestAuthorization()
      } catch {
        settings.savesToHealth = false
        healthProblem = error.localizedDescription
      }
    }
    changed()
  }

  private func updateHealth() async {
    guard settings.savesToHealth, HealthKitService.isAvailable else { return }
    guard health.canWrite else {
      healthProblem = "Turn on Plate by Plate under Sharing, Apps in the Health app."
      return
    }
    healthProblem = nil
    do {
      for id in library.deletedButInHealth {
        try await health.delete(id)
        library.healthHas(nil, of: id)
      }
      for entry in library.missingInHealth {
        // A corrected entry can have lost a nutrient, so the old one goes first.
        if library.inHealth[entry.id] != nil { try await health.delete(entry.id) }
        try await health.save(entry)
        library.healthHas(entry.version, of: entry.id)
      }
    } catch {
      healthProblem = error.localizedDescription
    }
  }

  // MARK: Refreshing

  /// Syncs with the server, then brings Apple Health up to date. One at a time: called during
  /// another, it goes round once more.
  func refresh() async {
    // It can't be read between starting the phone and unlocking it.
    if !canSave {
      alert = nil
      load()
      guard canSave else { return }
    }
    if let refreshing {
      refreshAgain = true
      await refreshing.value
      return
    }
    let task = Task {
      repeat {
        refreshAgain = false
        await sync()
        await updateHealth()
      } while refreshAgain
      refreshing = nil
      saveNow()
    }
    refreshing = task
    await task.value
  }

  private func sync() async {
    guard let address = settings.serverAddress else { return }
    guard let token = Keychain.server.token else {
      serverProblem = "The server's token is missing. Connect again in Settings."
      return
    }
    do {
      try await Sync.run(self, with: WebTransport(address: address, token: token))
      serverProblem = nil
      lastSync = .now
    } catch is CancellationError {
    } catch {
      serverProblem = error.localizedDescription
    }
  }

  /// Asks iOS to run the app now and then, for what an assistant logged. It decides when.
  func scheduleBackgroundRefresh() {
    guard settings.serverAddress != nil else { return }
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
    request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
    try? BGTaskScheduler.shared.submit(request)
  }
}
