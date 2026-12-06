import SwiftUI

@main
struct ScribeApp: App {
    @State private var app = AppCoordinator()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environment(app)
                .onAppear { app.permissions.refresh() }
        } label: {
            Image(systemName: app.phase == .recording ? "waveform.circle.fill" : "waveform")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(app.settings)
                .environment(app.models)
                .environment(app)
        }
    }
}
