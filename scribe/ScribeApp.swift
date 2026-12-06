import SwiftUI

@main
struct ScribeApp: App {
    @State private var app = AppCoordinator()

    var body: some Scene {
        MenuBarExtra("Scribe", systemImage: "waveform") {
            MenuBarContent()
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(app.settings)
                .environment(app.models)
        }
    }
}
