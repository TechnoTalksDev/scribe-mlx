import Foundation
import Observation

/// Every user setting, saved to UserDefaults as soon as it changes. Read fresh at the start of each recording.
@MainActor @Observable
final class SettingsStore {
    enum Hotkey: String, CaseIterable, Identifiable {
        case rightOption, rightCommand, leftOption, fn
        var id: Self { self }
        var title: String {
            switch self {
            case .rightOption: "Right Option (⌥)"
            case .rightCommand: "Right Command (⌘)"
            case .leftOption: "Left Option (⌥)"
            case .fn: "Fn / Globe (🌐)"
            }
        }
        /// Virtual key code macOS reports in flagsChanged events.
        var keyCode: Int64 {
            switch self {
            case .rightOption: 61
            case .rightCommand: 54
            case .leftOption: 58
            case .fn: 63
            }
        }
    }

    enum LiveText: String, CaseIterable, Identifiable {
        case automatic, always, never
        var id: Self { self }
        var title: String {
            switch self {
            case .automatic: "Automatic (off in Low Power Mode)"
            case .always: "Always"
            case .never: "Never"
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    var hotkey: Hotkey { didSet { defaults.set(hotkey.rawValue, forKey: "hotkey") } }
    var cleanupEnabled: Bool { didSet { defaults.set(cleanupEnabled, forKey: "cleanupEnabled") } }
    var liveText: LiveText { didSet { defaults.set(liveText.rawValue, forKey: "liveText") } }
    var preloadModels: Bool { didSet { defaults.set(preloadModels, forKey: "preloadModels") } }
    /// Minutes of inactivity before models are unloaded; 0 means never.
    var unloadAfterMinutes: Int { didSet { defaults.set(unloadAfterMinutes, forKey: "unloadAfterMinutes") } }
    var whisperModelID: String { didSet { defaults.set(whisperModelID, forKey: "whisperModelID") } }
    /// nil means "None, raw text only" (stored as "").
    var llmModelID: String? { didSet { defaults.set(llmModelID ?? "", forKey: "llmModelID") } }
    var customLLMIDs: [String] { didSet { defaults.set(customLLMIDs, forKey: "customLLMIDs") } }
    var typingWPM: Int { didSet { defaults.set(typingWPM, forKey: "typingWPM") } }
    /// nil means use the built-in prompt.
    var customCleanupPrompt: String? { didSet { defaults.set(customCleanupPrompt, forKey: "customCleanupPrompt") } }
    /// Opt-out anonymous stats; `Analytics` reads this key directly.
    static let shareUsageStatsKey = "shareUsageStats"
    var shareUsageStats: Bool { didSet { defaults.set(shareUsageStats, forKey: Self.shareUsageStatsKey) } }

    init(defaults: UserDefaults = .standard, catalog: ModelCatalog = .bundled) {
        self.defaults = defaults
        hotkey = Hotkey(rawValue: defaults.string(forKey: "hotkey") ?? "") ?? .rightOption
        cleanupEnabled = defaults.object(forKey: "cleanupEnabled") as? Bool ?? true
        liveText = LiveText(rawValue: defaults.string(forKey: "liveText") ?? "") ?? .automatic
        preloadModels = defaults.bool(forKey: "preloadModels")
        unloadAfterMinutes = defaults.object(forKey: "unloadAfterMinutes") as? Int ?? 5
        whisperModelID = defaults.string(forKey: "whisperModelID") ?? catalog.defaultWhisper
        let llm = defaults.string(forKey: "llmModelID") ?? catalog.defaultLLM
        llmModelID = llm.isEmpty ? nil : llm
        customLLMIDs = defaults.stringArray(forKey: "customLLMIDs") ?? []
        typingWPM = defaults.object(forKey: "typingWPM") as? Int ?? 40
        customCleanupPrompt = defaults.string(forKey: "customCleanupPrompt")
        shareUsageStats = defaults.object(forKey: Self.shareUsageStatsKey) as? Bool ?? true
    }
}
