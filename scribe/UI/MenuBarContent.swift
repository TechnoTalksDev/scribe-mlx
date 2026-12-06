import SwiftUI

struct MenuBarContent: View {
    @Environment(AppCoordinator.self) private var app
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var settings = app.settings
        Text(status)
        Divider()
        Toggle("Cleanup", isOn: $settings.cleanupEnabled)
        Text("Speech: \(app.models.model(id: settings.whisperModelID)?.name ?? "None")")
        Text("Cleanup: \(settings.llmModelID.flatMap { app.models.model(id: $0)?.name } ?? "None")")
        Divider()
        Button("Settings…") {
            NSApp.activate()  // no Dock icon, so bring the app forward first
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Quit Scribe") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String {
        if !app.permissions.isGranted(.inputMonitoring) || !app.permissions.isGranted(.microphone) {
            return "Needs permissions (open Settings)"
        }
        return switch app.phase {
        case .recording: "Listening…"
        case .finalizing, .cleaning, .inserting: "Working…"
        default: "Hold \(app.settings.hotkey.title) to dictate"
        }
    }
}
