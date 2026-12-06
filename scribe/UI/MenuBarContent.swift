import SwiftUI

struct MenuBarContent: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            NSApp.activate()  // no Dock icon, so bring the app forward first
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Debug Window") {
            NSApp.activate()
            openWindow(id: "debug")
        }
        Divider()
        Button("Quit Scribe") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
