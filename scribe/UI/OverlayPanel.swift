import AppKit
import SwiftUI

/// A floating, click-through panel that never takes focus (stealing focus would break pasting).
final class OverlayPanel: NSPanel {
    init(rootView: some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = NSHostingView(rootView: rootView)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the pill while a session runs and removes the panel from the screen afterwards.
@MainActor
final class OverlayController {
    private let panel: OverlayPanel
    private var hideTask: Task<Void, Never>?

    init(coordinator: AppCoordinator) {
        panel = OverlayPanel(rootView: OverlayView().environment(coordinator))
    }

    func setVisible(_ visible: Bool) {
        hideTask?.cancel()
        if visible {
            guard !panel.isVisible else { return }
            position()
            panel.orderFrontRegardless()
        } else if panel.isVisible {
            // Let SwiftUI's fade-out finish, then take the panel off screen entirely (no idle rendering).
            hideTask = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                panel.orderOut(nil)
            }
        }
    }

    /// Bottom-center of the screen the user is working on, about 80 pt above the bottom edge.
    private func position() {
        // shortcut: uses the screen under the mouse as a stand-in for the focused window's screen; use AX focused-window frame if that proves wrong on multi-display setups.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 80 - 20))
    }
}
