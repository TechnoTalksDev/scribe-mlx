import Aptabase
import Foundation

/// Anonymous usage stats sent to a self-hosted Aptabase. Off when the user turns off
/// "Share anonymous usage stats", in tests, and in builds without an app key (only release.sh sets one).
/// The README lists everything sent; keep it in sync when adding events.
enum Analytics {
    private static let appKey = Bundle.main.object(forInfoDictionaryKey: "AptabaseAppKey") as? String ?? ""
    private static let host = "https://scribe-analytics.technotalks.net"
    private static let monthKey = "analyticsLastActiveMonth"

    private static var enabled: Bool {
        !appKey.isEmpty && !AppCoordinator.isHeadless
            && UserDefaults.standard.object(forKey: SettingsStore.shareUsageStatsKey) as? Bool ?? true
    }

    static func start() {
        guard !appKey.isEmpty, !AppCoordinator.isHeadless else { return }
        // Only release.sh builds count as Release; install.sh builds Release config too, so the SDK's #if DEBUG can't tell.
        let isRelease = Bundle.main.object(forInfoDictionaryKey: "AptabaseRelease") as? String == "YES"
        Aptabase.shared.initialize(appKey: appKey, with: InitOptions(host: host, trackingMode: isRelease ? .asRelease : .asDebug))
    }

    static func track(_ name: String, _ props: [String: any Value] = [:]) {
        guard enabled else { return }
        Aptabase.shared.trackEvent(name, with: props.merging(hardware) { mine, _ in mine })
        // Aptabase only polls after didBecomeActive, which a menu bar app rarely gets, so send now.
        Aptabase.shared.flush()
    }

    /// Aptabase has no user IDs, so monthly users = count of this event, sent at most once a month per Mac.
    static func trackMonthlyActive(_ props: [String: any Value], now: Date = .now) {
        let defaults = UserDefaults.standard
        guard enabled, shouldSend(lastSent: defaults.string(forKey: monthKey), now: now) else { return }
        track("monthly_active", props)
        defaults.set(month(now), forKey: monthKey)
    }

    /// Aptabase's own deviceModel ("Mac15,6") doesn't say the chip or memory, so every event adds them.
    static var hardware: [String: any Value] {
        ["chip": chip, "ramGB": Int(ProcessInfo.processInfo.physicalMemory >> 30)]
    }

    /// "M3 Pro", from "Apple M3 Pro".
    private static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [UInt8](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        return String(decoding: name.prefix { $0 != 0 }, as: UTF8.self).replacingOccurrences(of: "Apple ", with: "")
    }

    static func shouldSend(lastSent: String?, now: Date) -> Bool { lastSent != month(now) }

    private static func month(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year!, c.month!)
    }
}
