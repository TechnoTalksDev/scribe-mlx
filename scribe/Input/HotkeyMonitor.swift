import CoreGraphics
import os

/// Watches one modifier key (e.g. Right Option) system-wide and reports hold/release.
/// Uses a listen-only event tap, which needs Input Monitoring permission.
@MainActor
final class HotkeyMonitor {
    enum Event { case pressed, released, cancelled }

    var hotkey: SettingsStore.Hotkey = .rightOption
    var onEvent: (Event) -> Void = { _ in }
    private(set) var isHeld = false
    private var tap: CFMachPort?

    /// Device-specific bits that tell the left and right modifier keys apart.
    private static func isDown(_ key: SettingsStore.Hotkey, _ flags: CGEventFlags) -> Bool {
        switch key {
        case .rightOption: flags.rawValue & 0x40 != 0   // NX_DEVICERALTKEYMASK
        case .leftOption: flags.rawValue & 0x20 != 0    // NX_DEVICELALTKEYMASK
        case .rightCommand: flags.rawValue & 0x10 != 0  // NX_DEVICERCMDKEYMASK
        case .fn: flags.contains(.maskSecondaryFn)
        }
    }

    /// Modifiers that must not be held when the hotkey goes down (so ⌥⇧ chords don't start dictation).
    private static func otherModifiersHeld(_ key: SettingsStore.Hotkey, _ flags: CGEventFlags) -> Bool {
        var others: CGEventFlags = [.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn]
        switch key {
        case .rightOption, .leftOption: others.remove(.maskAlternate)
        case .rightCommand: others.remove(.maskCommand)
        case .fn: others.remove(.maskSecondaryFn)
        }
        // The same modifier on the other side of the keyboard also counts as "other".
        let sameKindOtherSide: Bool = switch key {
        case .rightOption: flags.rawValue & 0x20 != 0
        case .leftOption: flags.rawValue & 0x40 != 0
        case .rightCommand: flags.rawValue & 0x08 != 0
        case .fn: false
        }
        return !flags.intersection(others).isEmpty || sameKindOtherSide
    }

    static var hasPermission: Bool { CGPreflightListenEventAccess() }

    /// Starts listening. Returns false if Input Monitoring isn't granted yet (and asks for it).
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard CGPreflightListenEventAccess() else {
            CGRequestListenEventAccess()
            return false
        }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: hotkeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.app.error("Couldn't create event tap")
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    fileprivate func handle(type: CGEventType, keyCode: Int64, flags: CGEventFlags) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            Log.app.info("Event tap was disabled by the system; re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown where isHeld:
            // Any key pressed while holding (Esc, or the hotkey used as a normal modifier) cancels.
            isHeld = false
            onEvent(.cancelled)
        case .flagsChanged where keyCode == hotkey.keyCode:
            let down = Self.isDown(hotkey, flags)
            if down, !isHeld, !Self.otherModifiersHeld(hotkey, flags) {
                isHeld = true
                onEvent(.pressed)
            } else if !down, isHeld {
                isHeld = false
                onEvent(.released)
            }
        case .flagsChanged where isHeld && Self.otherModifiersHeld(hotkey, flags):
            isHeld = false
            onEvent(.cancelled)
        default:
            break
        }
    }
}

/// C callback for the event tap. Runs on the main run loop; kept tiny.
nonisolated private func hotkeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                               userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let userInfo {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        nonisolated(unsafe) let pointer = userInfo  // the tap's run loop source is on the main run loop
        MainActor.assumeIsolated {
            Unmanaged<HotkeyMonitor>.fromOpaque(pointer).takeUnretainedValue()
                .handle(type: type, keyCode: keyCode, flags: flags)
        }
    }
    return Unmanaged.passUnretained(event)
}
