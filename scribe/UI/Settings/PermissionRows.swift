import SwiftUI

/// One row per permission with its status and a button to grant it.
struct PermissionRows: View {
    @Environment(AppCoordinator.self) private var app

    var body: some View {
        ForEach(Permissions.Kind.allCases) { kind in
            LabeledContent {
                if app.permissions.isGranted(kind) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityLabel("Granted")
                } else {
                    Button("Grant…") { app.permissions.request(kind) }
                }
            } label: {
                Text(kind.title)
                Text(kind.purpose)
            }
        }
    }
}
