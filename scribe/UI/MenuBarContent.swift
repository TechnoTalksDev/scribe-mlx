import SwiftUI

struct MenuBarContent: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") {
            NSApp.activate()  // no Dock icon, so bring the app forward first
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Scribe") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
