// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import PlateCore
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    NavigationStack {
      Form {
        Section {
          NavigationLink {
            ServerForm(
              title: "Server", address: model.settings.serverAddress,
              example: "https://plate.example.com",
              footer:
                "Your own plated server, which assistants log food to over MCP. The token is the one in its token file. What's on this phone is added to what's there.",
              connect: model.connect, disconnect: model.disconnect)
          } label: {
            LabeledContent("Server", value: model.settings.serverAddress?.host() ?? "Off")
          }
          NavigationLink {
            ServerForm(
              title: "Mealie", address: model.settings.mealieAddress,
              example: "https://meals.example.com",
              footer:
                "Your own Mealie, to log its recipes. Make a token in Mealie under Profile, Manage API Tokens.",
              connect: model.connectMealie, disconnect: model.disconnectMealie)
          } label: {
            LabeledContent("Mealie", value: model.settings.mealieAddress?.host() ?? "Off")
          }
        } footer: {
          Text("Both are optional. Without them, everything stays on this phone.")
        }
        if HealthKitService.isAvailable {
          Section {
            Toggle(
              "Save to Apple Health",
              isOn: Binding(
                get: { model.settings.savesToHealth },
                set: { on in Task { await model.setSavesToHealth(on) } }))
            if let problem = model.healthProblem {
              Text(problem).foregroundStyle(.secondary)
            }
          } footer: {
            Text(
              "Everything you log, with every nutrient it lists except trans fat and added sugar, which Health has no place for."
            )
          }
        }
        Section {
          LabeledContent("Version", value: version)
          Link(
            "Source code", destination: URL(string: "https://github.com/red-oxide/plate-by-plate")!)
        } footer: {
          Text("Not medical advice. Totals are only as good as what was entered.")
        }
      }
      .navigationTitle("Settings")
    }
  }

  private var version: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    return "\(version) (\(info?["CFBundleVersion"] as? String ?? "?"))"
  }
}

/// The address of a server and its token.
private struct ServerForm: View {
  let title: String
  let isConnected: Bool
  let example: String
  let footer: String
  let connect: (URL, String) async throws -> Void
  let disconnect: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var address: String
  @State private var token = ""
  @State private var problem: String?
  @State private var isConnecting = false

  init(
    title: String, address: URL?, example: String, footer: String,
    connect: @escaping (URL, String) async throws -> Void, disconnect: @escaping () -> Void
  ) {
    self.title = title
    isConnected = address != nil
    self.example = example
    self.footer = footer
    self.connect = connect
    self.disconnect = disconnect
    _address = State(initialValue: address?.absoluteString ?? "")
  }

  var body: some View {
    Form {
      Section {
        TextField("Address", text: $address, prompt: Text(verbatim: example))
          .keyboardType(.URL)
          .textContentType(.URL)
        SecureField(isConnected ? "New token" : "Token", text: $token)
      } footer: {
        Text(footer)
      }
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      Section {
        Button {
          Task { await tryConnecting() }
        } label: {
          HStack {
            Text("Connect")
            if isConnecting {
              Spacer()
              ProgressView()
            }
          }
        }
        .disabled(address.tidied == nil || token.tidied == nil || isConnecting)
        if isConnected {
          Button("Disconnect", role: .destructive) {
            disconnect()
            dismiss()
          }
        }
      } footer: {
        if let problem { Text(problem).foregroundStyle(.red) }
      }
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func tryConnecting() async {
    guard let url = ServerAddress.parse(address) else {
      problem = "Enter an https address, such as \(example)."
      return
    }
    isConnecting = true
    defer { isConnecting = false }
    do {
      try await connect(url, token.trimmingCharacters(in: .whitespacesAndNewlines))
      dismiss()
    } catch {
      problem = error.localizedDescription
    }
  }
}
