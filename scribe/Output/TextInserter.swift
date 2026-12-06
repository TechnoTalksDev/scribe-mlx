import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text at the cursor of the focused app.
protocol TextInserting {
    func insert(_ text: String) async -> InsertResult
}

enum InsertResult: Equatable {
    case pasted
    /// Text was left on the clipboard because pasting wasn't possible.
    case copiedOnly(reason: String)
}

/// Pastes via the clipboard plus a synthetic ⌘V, then restores what was on the clipboard before.
@MainActor
final class TextInserter: TextInserting {
    private let pasteboard: NSPasteboard
    private let canPostEvents: () -> Bool
    private let isSecureInput: () -> Bool
    private let postPaste: () -> Void

    init(pasteboard: NSPasteboard = .general,
         canPostEvents: @escaping () -> Bool = { AXIsProcessTrusted() },
         isSecureInput: @escaping () -> Bool = { IsSecureEventInputEnabled() },
         postPaste: @escaping () -> Void = TextInserter.postCommandV) {
        self.pasteboard = pasteboard
        self.canPostEvents = canPostEvents
        self.isSecureInput = isSecureInput
        self.postPaste = postPaste
    }

    func insert(_ text: String) async -> InsertResult {
        let saved = saveItems()
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Marks the clip as temporary and private so clipboard managers skip it (nspasteboard.org).
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.writeObjects([item])
        let ourChangeCount = pasteboard.changeCount

        guard canPostEvents() else { return .copiedOnly(reason: "Copied. Grant Accessibility to paste automatically") }
        guard !isSecureInput() else { return .copiedOnly(reason: "Copied. Secure field: paste it yourself") }

        try? await Task.sleep(for: .milliseconds(50))
        postPaste()
        try? await Task.sleep(for: .milliseconds(300))
        // Only restore if nobody (the user, another app) has changed the clipboard since.
        if pasteboard.changeCount == ourChangeCount { restore(saved) }
        return .pasted
    }

    private func saveItems() -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private func restore(_ items: [NSPasteboardItem]) {
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    nonisolated static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(kVK_ANSI_V)  // virtual key 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
