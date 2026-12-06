import AppKit
import ApplicationServices
import AVFoundation
import Observation

/// Status of the three permissions Scribe needs. Call `refresh()` when Settings appears or the app activates.
@MainActor @Observable
final class Permissions {
    enum Kind: CaseIterable, Identifiable {
        case microphone, inputMonitoring, accessibility
        var id: Self { self }

        var title: String {
            switch self {
            case .microphone: "Microphone"
            case .inputMonitoring: "Input Monitoring"
            case .accessibility: "Accessibility"
            }
        }

        var purpose: String {
            switch self {
            case .microphone: "Records while you hold the key"
            case .inputMonitoring: "Detects the dictation key in any app"
            case .accessibility: "Pastes the text at your cursor"
            }
        }

        var settingsURL: URL {
            let pane = switch self {
            case .microphone: "Privacy_Microphone"
            case .inputMonitoring: "Privacy_ListenEvent"
            case .accessibility: "Privacy_Accessibility"
            }
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
        }
    }

    private(set) var granted: [Kind: Bool] = [:]

    init() { refresh() }

    func refresh() {
        granted = [
            .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            .inputMonitoring: CGPreflightListenEventAccess(),
            .accessibility: AXIsProcessTrusted(),
        ]
    }

    func isGranted(_ kind: Kind) -> Bool { granted[kind] ?? false }

    /// Shows the system prompt where one exists, then opens the matching System Settings pane.
    func request(_ kind: Kind) {
        switch kind {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task { _ = await AVCaptureDevice.requestAccess(for: .audio); refresh() }
                return
            }
        case .inputMonitoring:
            if CGRequestListenEventAccess() { refresh(); return }
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if AXIsProcessTrustedWithOptions(options) { refresh(); return }
        }
        NSWorkspace.shared.open(kind.settingsURL)
    }
}
