import SwiftUI

@main
struct ScribeApp: App {
    @State private var app = AppCoordinator()

    var body: some Scene {
        MenuBarExtra("Scribe", systemImage: "waveform") {
            MenuBarContent()
                .environment(app)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(app.settings)
                .environment(app.models)
                .environment(app)
        }

        Window("Scribe Debug", id: "debug") {
            DebugView().environment(app)
        }
    }
}
