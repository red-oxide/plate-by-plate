// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// The address of a server you run, as typed into Settings.
public enum ServerAddress {
  /// Cleans up what was typed: adds https:// and drops a trailing slash, query or fragment. A
  /// path stays, for a server under one. Nil unless it's an https address: the access token
  /// goes to it with every request.
  public static func parse(_ text: String) -> URL? {
    var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
    if !typed.contains("://") { typed = "https://" + typed }
    guard var parts = URLComponents(string: typed), parts.scheme?.lowercased() == "https",
      let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
    else { return nil }
    parts.scheme = "https"
    parts.query = nil
    parts.fragment = nil
    while parts.path.hasSuffix("/") { parts.path.removeLast() }
    return parts.url
  }
}
