import SwiftUI

/// First-run setup: intro, permissions, models, dictation key. Opens on first launch and from the menu.
struct OnboardingView: View {
    enum Page: Int, CaseIterable { case intro, permissions, models, hotkey }

    static let doneKey = "didOnboard"

    @Environment(AppCoordinator.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// Saved so the relaunch macOS forces after granting Input Monitoring resumes on the same page.
    @AppStorage("onboardingPage") private var page = Page.intro

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case .intro: IntroPage()
                case .permissions: PermissionsPage()
                case .models: ModelsPage()
                case .hotkey: HotkeyPage()
                }
            }
            .id(page)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 36)
            footer
        }
        .frame(width: 540, height: 520)
        .onAppear { NSApp.activate() }  // no Dock icon, so bring the window forward
        .onDisappear { app.startHotkey() }  // applies the chosen key and a newly granted Input Monitoring permission
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { p in
                    Circle()
                        .fill(p == page ? Color.primary : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(page.rawValue + 1) of \(Page.allCases.count)")
            Spacer()
            if page != .intro {
                Button("Back") { go(-1) }
            }
            Button(page == .hotkey ? "Done" : "Continue") {
                if page == .hotkey { finish() } else { go(1) }
            }
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
        .padding(20)
    }

    /// Only Done finishes setup; closing early or quitting brings the window back on next launch.
    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        page = .intro  // "Welcome…" from the menu starts from the top
        dismiss()
    }

    private func go(_ step: Int) {
        withAnimation(.smooth(duration: 0.2)) { page = Page(rawValue: page.rawValue + step)! }
    }
}

/// Icon, title and one explanatory line at the top of each page.
private struct PageHeader<Icon: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var icon: Icon

    var body: some View {
        VStack(spacing: 10) {
            icon
            Text(title).font(.largeTitle.bold())
            Text(subtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 48)
    }
}

private extension PageHeader where Icon == AnyView {
    init(symbol: String, title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) {
            AnyView(Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(.tint).frame(height: 56))
        }
    }
}

private struct IntroPage: View {
    var body: some View {
        VStack(spacing: 28) {
            PageHeader(title: "Welcome to Scribe",
                       subtitle: "Dictate into any app on your Mac.") {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            }
            VStack(alignment: .leading, spacing: 18) {
                feature("mic", "Hold to talk", "Hold a key, speak, and let go. The text appears where your cursor is.")
                feature("sparkles", "Cleaned up for you", "Filler words and self-corrections are tidied before the text is inserted.")
                feature("lock", "Private by design", "Speech and cleanup run on this Mac. Your voice never leaves it.")
            }
            .padding(.horizontal, 64)
        }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PermissionsPage: View {
    @Environment(AppCoordinator.self) private var app

    var body: some View {
        VStack(spacing: 8) {
            PageHeader(symbol: "lock.shield", title: "Permissions",
                       subtitle: "Scribe needs three permissions. Each one opens a system prompt or System Settings.")
            Form { PermissionRows() }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .padding(.horizontal, 24)
        }
        .task {
            // Grants happen in System Settings, which doesn't notify us, so poll while this page is shown.
            while !Task.isCancelled {
                app.permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct ModelsPage: View {
    @Environment(AppCoordinator.self) private var app

    var body: some View {
        VStack(spacing: 8) {
            PageHeader(symbol: "cpu", title: "Models",
                       subtitle: "These run on your Mac. The recommended ones are below; you can change them later in Settings.")
            Form {
                if let speech = app.models.model(id: app.models.catalog.defaultWhisper) {
                    Section("Speech") { OnboardingModelRow(model: speech) }
                }
                if let cleanup = app.models.model(id: app.models.catalog.defaultLLM) {
                    Section {
                        OnboardingModelRow(model: cleanup)
                    } header: {
                        Text("Cleanup")
                    } footer: {
                        Text("Optional. Without it, Scribe inserts exactly what it heard.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .padding(.horizontal, 24)
        }
    }
}

/// A recommended model with its download state. Downloading also selects it.
private struct OnboardingModelRow: View {
    @Environment(AppCoordinator.self) private var app
    let model: CatalogModel

    var body: some View {
        LabeledContent {
            switch app.models.state(of: model) {
            case .notDownloaded:
                Button("Download", action: download)
            case .downloading(let fraction):
                ProgressView(value: fraction).frame(width: 100)
            case .ready:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                Button("Retry", action: download)
            }
        } label: {
            Text(model.name)
            Text(model.subtitle)
        }
    }

    private func download() {
        if model.kind == .whisper { app.settings.whisperModelID = model.id } else { app.settings.llmModelID = model.id }
        app.models.download(model)
    }
}

private struct HotkeyPage: View {
    @Environment(AppCoordinator.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        VStack(spacing: 24) {
            PageHeader(symbol: "keyboard", title: "Dictation Key",
                       subtitle: "Hold this key to talk, and let go to insert the text.")
            VStack(alignment: .leading, spacing: 12) {
                Picker("Hold to talk", selection: $settings.hotkey) {
                    ForEach(SettingsStore.Hotkey.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if settings.hotkey == .fn {
                    Text("macOS may also open the emoji picker on Fn. Change “Press 🌐 key to” in Keyboard settings if it does.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 120)
            .frame(maxWidth: .infinity, alignment: .leading)
            Label {
                Text("Scribe lives in the menu bar. Find settings there anytime.")
            } icon: {
                Image("MenuBarIcon")
            }
            .foregroundStyle(.secondary)
            .padding(.top, 8)
        }
    }
}
