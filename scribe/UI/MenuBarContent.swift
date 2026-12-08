import SwiftUI

struct MenuBarContent: View {
    @Environment(AppCoordinator.self) private var app
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = app.settings
        // A button, not Text, so the status isn't greyed out; clicking it opens Settings for details.
        if let warning {
            Button(warning, systemImage: "exclamationmark.triangle", action: showSettings)
        } else {
            Button(status, action: showSettings)
        }
        if let version = app.availableUpdate {
            Button("Update available: Scribe \(version)…", systemImage: "arrow.down.circle") {
                NSApp.activate()
                app.updater.checkForUpdates(nil)
            }
        }
        if app.speechLoaded {
            // An absolute time, since the menu doesn't re-render while open.
            Text(app.unloadAt.map { "Models in memory until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Models in memory")
        }
        Divider()
        Toggle("Cleanup", isOn: $settings.cleanupEnabled)
        Text("Speech: \(app.models.model(id: settings.whisperModelID)?.name ?? "None")")
        Text("Cleanup: \(settings.llmModelID.flatMap { app.models.model(id: $0)?.name } ?? "None")")
        Divider()
        Button("Welcome…") {
            NSApp.activate()
            openWindow(id: "welcome")
        }
        Button("Settings…", action: showSettings)
            .keyboardShortcut(",")
        Button("Quit Scribe") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showSettings() {
        NSApp.activate()  // no Dock icon, so bring the app forward first
        openSettings()
    }

    /// A setup problem that stops dictation; shown with a warning icon.
    private var warning: String? {
        if !Permissions.Kind.allCases.allSatisfy(app.permissions.isGranted) {
            return "Needs permissions (open Settings)"
        }
        guard let speech = app.models.model(id: app.settings.whisperModelID), app.models.isReady(speech) else {
            return "No speech model (open Settings)"
        }
        if let error = app.modelLoadError {
            return "\(error) (open Settings)"
        }
        return nil
    }

    private var status: String {
        switch app.phase {
        case .recording: "Listening…"
        case .finalizing, .cleaning, .inserting: "Working…"
        default: "Hold \(app.settings.hotkey.title) to dictate"
        }
    }
}
