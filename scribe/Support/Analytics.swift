import Aptabase
import Foundation

/// Anonymous usage stats sent to a self-hosted Aptabase. Off when the user turns off
/// "Share anonymous usage stats", in tests, and in builds without an app key (only release.sh sets one).
/// The README lists everything sent; keep it in sync when adding events.
enum Analytics {
    private static let appKey = Bundle.main.object(forInfoDictionaryKey: "AptabaseAppKey") as? String ?? ""
    private static let host = "https://REPLACE-with-your-aptabase-host"
    private static let monthKey = "analyticsLastActiveMonth"

    private static var enabled: Bool {
        !appKey.isEmpty && !AppCoordinator.isHeadless
            && UserDefaults.standard.object(forKey: SettingsStore.shareUsageStatsKey) as? Bool ?? true
    }

    static func start() {
        guard !appKey.isEmpty, !AppCoordinator.isHeadless else { return }
        Aptabase.shared.initialize(appKey: appKey, with: InitOptions(host: host))
    }

    static func track(_ name: String, _ props: [String: any Value] = [:]) {
        guard enabled else { return }
        Aptabase.shared.trackEvent(name, with: props)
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

    static func shouldSend(lastSent: String?, now: Date) -> Bool { lastSent != month(now) }

    private static func month(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year!, c.month!)
    }
}
