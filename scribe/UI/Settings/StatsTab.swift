import Charts
import SwiftUI

struct StatsTab: View {
    @Environment(AppCoordinator.self) private var app
    @State private var confirmReset = false

    var body: some View {
        @Bindable var settings = app.settings
        let stats = app.stats
        let all = stats.total()
        Form {
            Section("Words Transcribed") {
                HStack {
                    StatBox(title: "Today", value: stats.today().words.formatted())
                    StatBox(title: "This Week", value: stats.thisWeek().words.formatted())
                    StatBox(title: "All Time", value: all.words.formatted())
                }
                Chart(stats.lastSevenDays(), id: \.day) { day in
                    BarMark(x: .value("Day", day.day, unit: .day), y: .value("Words", day.words))
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated)) } }
                .frame(height: 140)
                .accessibilityLabel("Words per day for the last 7 days")
            }

            Section("All Time") {
                LabeledContent("Sessions", value: all.sessions.formatted())
                LabeledContent("Speech time", value: Duration.seconds(all.speechSeconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                LabeledContent("Average speaking pace", value: all.speechSeconds > 0 ? "\(Int(Double(all.words) / (all.speechSeconds / 60))) words/min" : "—")
                LabeledContent("Estimated time saved", value: timeSaved(all, wpm: settings.typingWPM))
                Stepper("Assumed typing speed: \(settings.typingWPM) WPM", value: $settings.typingWPM, in: 10...150, step: 5)
            }

            Section("Performance") {
                LabeledContent("Average transcription", value: average(all.whisperMsTotal, over: all.sessions))
                LabeledContent("Average cleanup", value: average(all.cleanupMsTotal, over: all.cleanupAttempts))
                LabeledContent("Cleanup fallback rate", value: all.cleanupAttempts > 0
                    ? (Double(all.cleanupFallbacks) / Double(all.cleanupAttempts)).formatted(.percent.precision(.fractionLength(0)))
                    : "—")
            }

            Section {
                Button("Reset Stats…", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset all usage stats?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { stats.reset() }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func average(_ totalMs: Int, over count: Int) -> String {
        count > 0 ? "\(totalMs / count) ms" : "—"
    }

    /// Typing time for the same words minus the time spent speaking. An estimate.
    private func timeSaved(_ s: DailyStats, wpm: Int) -> String {
        let saved = max(0, Double(s.words) / Double(wpm) * 60 - s.speechSeconds)
        return "about " + Duration.seconds(saved).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

private struct StatBox: View {
    var title: String
    var value: String

    var body: some View {
        GroupBox {
            VStack {
                Text(value).font(.title2.monospacedDigit())
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
