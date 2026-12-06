import AppKit
import Foundation
import Observation

/// Usage counters for one day. No transcript text is ever stored.
nonisolated struct DailyStats: Codable, Equatable, Sendable {
    var date: String  // yyyy-MM-dd, local time
    var words = 0
    var sessions = 0
    var speechSeconds = 0.0
    var whisperMsTotal = 0
    var cleanupMsTotal = 0
    var cleanupAttempts = 0
    var cleanupFallbacks = 0
}

/// One finished dictation, as counted by the stats.
nonisolated struct SessionRecord: Sendable {
    var words: Int
    var speechSeconds: Double
    var whisperMs: Int
    var cleanupMs: Int?        // nil when cleanup didn't run
    var cleanupFellBack: Bool
}

/// Keeps daily counters in memory and writes stats.json in Application Support (debounced).
@MainActor @Observable
final class StatsStore {
    private(set) var days: [DailyStats] = []
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let calendar: Calendar

    static let defaultURL = URL.applicationSupportDirectory.appending(path: "Scribe/stats.json")

    init(fileURL: URL = StatsStore.defaultURL, calendar: Calendar = .current) {
        self.fileURL = fileURL
        self.calendar = calendar
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([DailyStats].self, from: data) {
            days = saved
        }
        // Don't lose a pending debounced write when the app quits.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    func key(for date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func record(_ session: SessionRecord, on date: Date = .now) {
        let k = key(for: date)
        if days.last?.date != k, !days.contains(where: { $0.date == k }) { days.append(DailyStats(date: k)) }
        let i = days.firstIndex { $0.date == k }!
        days[i].words += session.words
        days[i].sessions += 1
        days[i].speechSeconds += session.speechSeconds
        days[i].whisperMsTotal += session.whisperMs
        if let ms = session.cleanupMs {
            days[i].cleanupAttempts += 1
            days[i].cleanupMsTotal += ms
            if session.cleanupFellBack { days[i].cleanupFallbacks += 1 }
        }
        scheduleSave()
    }

    func reset() {
        days = []
        scheduleSave()
    }

    /// Totals for the days that pass `include`.
    func total(where include: (DailyStats) -> Bool = { _ in true }) -> DailyStats {
        days.filter(include).reduce(into: DailyStats(date: "")) { sum, d in
            sum.words += d.words
            sum.sessions += d.sessions
            sum.speechSeconds += d.speechSeconds
            sum.whisperMsTotal += d.whisperMsTotal
            sum.cleanupMsTotal += d.cleanupMsTotal
            sum.cleanupAttempts += d.cleanupAttempts
            sum.cleanupFallbacks += d.cleanupFallbacks
        }
    }

    func today(_ now: Date = .now) -> DailyStats { total { $0.date == key(for: now) } }

    func thisWeek(_ now: Date = .now) -> DailyStats {
        let keys = Set((0..<7).compactMap { offset -> String? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  calendar.isDate(day, equalTo: now, toGranularity: .weekOfYear) else { return nil }
            return key(for: day)
        })
        return total { keys.contains($0.date) }
    }

    /// Words per day for the last 7 days, oldest first (days without dictation count as 0).
    func lastSevenDays(_ now: Date = .now) -> [(day: Date, words: Int)] {
        (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now)) else { return nil }
            return (day, days.first { $0.date == key(for: day) }?.words ?? 0)
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = days, url = fileURL
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            Self.write(snapshot, to: url)
        }
    }

    /// Writes immediately (used on quit and in tests).
    func flush() {
        saveTask?.cancel()
        Self.write(days, to: fileURL)
    }

    private nonisolated static func write(_ days: [DailyStats], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(days).write(to: url, options: .atomic)
    }
}
