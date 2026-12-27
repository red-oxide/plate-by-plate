// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// A request to a server, relative to its address.
public struct ServerRequest: Equatable, Sendable {
  public enum Method: String, Sendable {
    case get = "GET"
    case put = "PUT"
    case delete = "DELETE"
  }

  public var method: Method
  public var path: String
  public var query: [String: String]
  public var body: Data?

  public init(
    _ method: Method, _ path: String, query: [String: String] = [:], body: Data? = nil
  ) {
    self.method = method
    self.path = path
    self.query = query
    self.body = body
  }
}

public struct ServerAnswer: Sendable {
  public var status: Int
  public var body: Data

  public init(status: Int, body: Data = Data()) {
    self.status = status
    self.body = body
  }
}

/// Carries requests to a server. The app's uses URLSession; tests have their own.
public protocol Transport: Sendable {
  func send(_ request: ServerRequest) async throws -> ServerAnswer
}

public enum ServerProblem: LocalizedError, Equatable {
  case tokenRefused
  case notFound
  case status(Int)
  case unreadable
  case refused([String])

  public var errorDescription: String? {
    switch self {
    case .tokenRefused: "The server doesn't accept the token."
    case .notFound: "There's no such server at that address."
    case .status(let status): "The server answered with an error (\(status))."
    case .unreadable: "The server's answer makes no sense."
    case .refused(let names):
      "The server didn't take \(names.formatted(.list(type: .and))). Check for mistakes."
    }
  }

  init(_ status: Int) {
    switch status {
    case 401, 403: self = .tokenRefused
    case 404: self = .notFound
    default: self = .status(status)
    }
  }
}

/// A page of what changed on the server.
struct Changes: Codable {
  var foods: [SavedFood] = []
  var entries: [LogEntry] = []
  var deletedFoods: [UUID] = []
  var deletedEntries: [UUID] = []
  var next: Int
  var more: Bool
}

/// Whoever keeps the library. Syncing takes a while, and it can change meanwhile.
@MainActor
public protocol LibraryHolder: AnyObject {
  var library: Library { get set }
}

@MainActor
public enum Sync {
  /// Sends what changed here, then takes in what changed there.
  public static func run(_ holder: some LibraryHolder, with server: some Transport) async throws {
    var refused = try await push(holder, server)
    if try await pull(holder, server) {
      refused = try await push(holder, server)
      _ = try await pull(holder, server)
    }
    if !refused.isEmpty { throw ServerProblem.refused(refused) }
  }

  /// The names of any the server found something wrong with. They stay pending.
  private static func push(_ holder: some LibraryHolder, _ server: some Transport) async throws
    -> [String]
  {
    var refused: [String] = []
    for item in holder.library.pending {
      let name =
        switch item {
        case .food(let id):
          try await push(item, "api/v1/foods/\(id)", id, \.foods, holder, server)
        case .entry(let id):
          try await push(item, "api/v1/entries/\(id)", id, \.entries, holder, server)
        }
      if let name { refused.append(name) }
    }
    return refused.sorted()
  }

  private static func push<T: Record>(
    _ item: Library.Item, _ path: String, _ id: UUID,
    _ records: WritableKeyPath<Library, [UUID: T]>, _ holder: some LibraryHolder,
    _ server: some Transport
  ) async throws -> String? {
    guard let sent = holder.library[keyPath: records][id] else {
      let answer = try await server.send(ServerRequest(.delete, path))
      guard answer.status == 204 else { throw ServerProblem(answer.status) }
      holder.library.pending.remove(item)
      return nil
    }
    let body = try PlateJSON.encoder().encode(sent)
    let answer = try await server.send(ServerRequest(.put, path, body: body))
    // It can have been changed again, or deleted, while that was on its way.
    let now = holder.library[keyPath: records][id]
    switch answer.status {
    case 200:
      if now == sent { settle(try decode(answer)) }
    case 409:
      let theirs: T = try decode(answer)
      if now == sent {
        settle(theirs)
      } else if let now {
        holder.library[keyPath: records][id] = now.renumbered(theirs.version + 1)
      }
    case 410: settle(nil)
    case 422: return sent.name
    default: throw ServerProblem(answer.status)
    }
    return nil

    func settle(_ record: T?) {
      holder.library[keyPath: records][id] = record
      holder.library.pending.remove(item)
    }
  }

  /// Whether the server turned out to be behind, as after restoring a backup, and has to be told
  /// everything again.
  private static func pull(_ holder: some LibraryHolder, _ server: some Transport) async throws
    -> Bool
  {
    var isBehind = false
    while true {
      let since = holder.library.cursor
      let answer = try await server.send(
        ServerRequest(.get, "api/v1/changes", query: ["since": String(since)]))
      guard answer.status == 200 else { throw ServerProblem(answer.status) }
      let changes: Changes = try decode(answer)
      if changes.next < since {
        holder.library.startOver()
        isBehind = true
        continue
      }
      holder.library.apply(changes)
      guard changes.more, changes.next > since else { return isBehind }
    }
  }

  private static func decode<T: Decodable>(_ answer: ServerAnswer) throws -> T {
    guard let value = try? PlateJSON.decoder().decode(T.self, from: answer.body) else {
      throw ServerProblem.unreadable
    }
    return value
  }
}

/// What saved foods and log entries have in common, for syncing them.
protocol Record: Codable, Equatable, Sendable {
  var name: String { get }
  var version: Int { get }
  func renumbered(_ version: Int) -> Self
}

extension SavedFood: Record {}
extension LogEntry: Record {}
