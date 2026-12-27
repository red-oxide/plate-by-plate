// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

@main
struct PlateByPlateApp: App {
  @State private var model = AppModel.launched()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .tint(.orange)
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .active: Task { await model.refresh() }
      case .background:
        model.saveNow()
        model.scheduleBackgroundRefresh()
      default: break
      }
    }
    .backgroundTask(.appRefresh(AppModel.refreshTask)) {
      await model.scheduleBackgroundRefresh()
      await model.refresh()
    }
  }
}

struct RootView: View {
  enum Screen: String { case today, foods, settings }

  @Environment(AppModel.self) private var model
  @State private var screen = Screen.launched

  var body: some View {
    @Bindable var model = model
    TabView(selection: $screen) {
      Tab("Today", systemImage: "fork.knife", value: Screen.today) { TodayView() }
      Tab("Foods", systemImage: "bookmark", value: Screen.foods) { FoodsView() }
      Tab("Settings", systemImage: "gearshape", value: Screen.settings) { SettingsView() }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.alert ?? "")
    }
  }
}
