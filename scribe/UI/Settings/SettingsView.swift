import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralTab() }
            Tab("Models", systemImage: "cpu") { ModelsTab() }
            Tab("Stats", systemImage: "chart.bar") { StatsTab() }
        }
        .frame(width: 560, height: 640)
    }
}
