import SwiftUI

@main
struct ScribeApp: App {
    @State private var app = AppCoordinator()

    init() {
        if CleanupEval.isRequested {
            Task { await CleanupEval.run(); exit(0) }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environment(app)
                .onAppear { app.permissions.refresh() }
        } label: {
            if app.phase == .recording {
                // NSImage keeps the asset's colors; a SwiftUI Image here gets flattened to a template.
                Image(nsImage: NSImage(named: "MenuBarIconRecording")!)
            } else {
                Image("MenuBarIcon")
            }
        }
        .menuBarExtraStyle(.menu)

        Window("Welcome to Scribe", id: "welcome") {
            OnboardingView().environment(app)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(
            UserDefaults.standard.bool(forKey: OnboardingView.doneKey) || AppCoordinator.isHeadless ? .suppressed : .presented)

        Settings {
            SettingsView()
                .environment(app.settings)
                .environment(app.models)
                .environment(app)
        }
    }
}

