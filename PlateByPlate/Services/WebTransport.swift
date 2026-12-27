// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import PlateCore

/// Sends requests to a server you run, with its token.
struct WebTransport: Transport {
  let address: URL
  let token: String

  private static let session: URLSession = {
    // Nothing cached or kept on disk.
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 20
    return URLSession(
      configuration: configuration, delegate: RedirectRefuser(), delegateQueue: nil)
  }()

  func send(_ request: ServerRequest) async throws -> ServerAnswer {
    guard
      var parts = URLComponents(
        url: address.appending(path: request.path), resolvingAgainstBaseURL: false)
    else { throw URLError(.badURL) }
    if !request.query.isEmpty {
      parts.queryItems = request.query.map { URLQueryItem(name: $0.key, value: $0.value) }
      // Left alone by URLComponents, but servers read it as a space.
      parts.percentEncodedQuery = parts.percentEncodedQuery?
        .replacingOccurrences(of: "+", with: "%2B")
    }
    guard let url = parts.url else { throw URLError(.badURL) }
    var message = URLRequest(url: url)
    message.httpMethod = request.method.rawValue
    message.httpBody = request.body
    message.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if request.body != nil {
      message.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, response) = try await Self.session.data(for: message)
    guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return ServerAnswer(status: response.statusCode, body: data)
  }
}

/// Following a redirect would send the token wherever it points.
private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
