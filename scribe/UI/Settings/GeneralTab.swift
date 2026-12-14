import ServiceManagement
import SwiftUI

struct GeneralTab: View {
    @Environment(AppCoordinator.self) private var app
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section("Dictation") {
                Picker("Hold to talk", selection: $settings.hotkey) {
                    ForEach(SettingsStore.Hotkey.allCases) { Text($0.title).tag($0) }
                }
                if settings.hotkey == .fn {
                    Text("macOS may also open the emoji picker on Fn. Change “Press 🌐 key to” in Keyboard settings if it does.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Clean up text with the LLM", isOn: $settings.cleanupEnabled)
                Picker("Live text while speaking", selection: $settings.liveText) {
                    ForEach(SettingsStore.LiveText.allCases) { Text($0.title).tag($0) }
                }
            }

            Section("Models") {
                Toggle("Preload models at launch", isOn: $settings.preloadModels)
                Picker("Unload models after idle", selection: $settings.unloadAfterMinutes) {
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                    Text("30 minutes").tag(30)
                    Text("Never").tag(0)
                }
            }

            Section("Startup") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Permissions") {
                PermissionRows()
            }

            Section("Privacy") {
                Toggle("Share anonymous usage stats", isOn: $settings.shareUsageStats)
                Text("App and macOS version, chip, models and features used. Audio and transcriptions are not shared.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                DisclosureGroup("Advanced") {
                    TextEditor(text: Binding(
                        get: { settings.customCleanupPrompt ?? CleanupPrompt.defaultSystemPrompt },
                        set: { settings.customCleanupPrompt = $0 == CleanupPrompt.defaultSystemPrompt ? nil : $0 }
                    ))
                    .font(.callout.monospaced())
                    .frame(minHeight: 160)
                    Button("Reset to Default") { settings.customCleanupPrompt = nil }
                        .disabled(settings.customCleanupPrompt == nil)
                }
            } header: {
                Text("Cleanup Prompt")
            }

            Section("About") {
                LabeledContent("Version", value: Self.version)
                Button("Check for Updates…") {
                    Analytics.track("check_for_updates")
                    app.updater.checkForUpdates(nil)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            app.permissions.refresh()
            app.startHotkey()  // picks up a newly granted Input Monitoring permission
        }
    }

    /// "1.0 (1)": marketing version and build number from Info.plist.
    private static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }()

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchError = nil
        } catch {
            launchError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
