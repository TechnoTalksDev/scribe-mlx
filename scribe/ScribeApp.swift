import SwiftUI

@main
struct ScribeApp: App {
    var body: some Scene {
        MenuBarExtra("Scribe", systemImage: "waveform") {
            Button("Quit Scribe") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)
    }
}
