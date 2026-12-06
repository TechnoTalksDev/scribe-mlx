import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Models", systemImage: "cpu") { ModelsTab() }
        }
        .frame(width: 560, height: 620)
    }
}
