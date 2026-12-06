import SwiftUI

/// Temporary window for checking the hotkey, mic level and permissions (replaced by the overlay in Milestone 5).
struct DebugView: View {
    @Environment(AppCoordinator.self) private var app

    var body: some View {
        Form {
            Section("Hotkey") {
                LabeledContent("Key", value: app.settings.hotkey.title)
                LabeledContent("Phase", value: "\(app.phase)")
                LabeledContent("Models", value: app.isLoadingModels ? "Loading…" : "—")
            }
            Section("Text") {
                (Text(app.live.stableText) + Text(" " + app.live.unstableText).foregroundStyle(.secondary))
                Text(app.finalText).bold()
            }
            Section("Level") {
                ProgressView(value: Double(app.level))
            }
            Section("Permissions") {
                PermissionRows()
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 400)
        .onAppear { app.permissions.refresh(); app.startHotkey() }
    }
}

/// One row per permission with its status and a button to grant it.
struct PermissionRows: View {
    @Environment(AppCoordinator.self) private var app

    var body: some View {
        ForEach(Permissions.Kind.allCases) { kind in
            let granted = app.permissions.isGranted(kind)
            LabeledContent {
                if granted {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityLabel("Granted")
                } else {
                    Button("Grant…") { app.permissions.request(kind) }
                }
            } label: {
                Text(kind.title)
                Text(kind.purpose)
            }
        }
    }
}
