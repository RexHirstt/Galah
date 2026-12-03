import AppKit
import CoreGraphics

/// Watches a single modifier key (fn by default) through a listen-only event tap.
final class Hotkey {
    static let keys: [String: (code: Int64, flag: CGEventFlags)] = [
        "fn": (63, .maskSecondaryFn),
        "right_option": (61, .maskAlternate),
        "left_option": (58, .maskAlternate),
        "right_command": (54, .maskCommand),
        "right_control": (62, .maskControl),
        "right_shift": (60, .maskShift),
    ]

    static let displayNames: [String: String] = [
        "fn": "fn", "right_option": "right ⌥", "left_option": "left ⌥", "right_command": "right ⌘",
        "right_control": "right ⌃", "right_shift": "right ⇧",
    ]

    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    private(set) var isDown = false
    private var tap: CFMachPort?
    private var code: Int64 = 63
    private var flag: CGEventFlags = .maskSecondaryFn

    init(name: String) { set(name) }

    func set(_ name: String) {
        let k = Hotkey.keys[name] ?? Hotkey.keys["fn"]!
        code = k.code
        flag = k.flag
        isDown = false
    }

    static var hasListenAccess: Bool { CGPreflightListenEventAccess() }
    /// Typing into other apps needs Accessibility; either check reflects it being on.
    static var hasPostAccess: Bool { AXIsProcessTrusted() || CGPreflightPostEventAccess() }

    /// Shows macOS's "would like to control this computer" prompt, which also adds the app
    /// to the Accessibility list and links straight to it.
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        CGRequestPostEventAccess()
    }

    /// Called when Space is pressed while the hotkey is held (fn+Space → hands-free).
    var onSpaceWhileHeld: () -> Void = {}
    private(set) var canSwallowSpace = false

    /// Tries an active tap first (so fn+Space's Space can be swallowed instead of typed),
    /// falling back to listen-only, which still sees fn.
    @discardableResult
    func start() -> Bool {
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let me = Unmanaged<Hotkey>.fromOpaque(refcon!).takeUnretainedValue()
            return me.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
        }
        var made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: callback, userInfo: refcon)
        canSwallowSpace = made != nil
        if made == nil {
            made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                     eventsOfInterest: mask, callback: callback, userInfo: refcon)
        }
        guard let tap = made else { return false }
        self.tap = tap
        let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Returns true to swallow the event.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyDown {
            // fn+Space: lock dictation on. Only swallow when this tap is allowed to.
            if isDown && keycode == 49 && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                onSpaceWhileHeld()
                return canSwallowSpace
            }
            return false
        }
        guard keycode == code else { return false }
        let down = event.flags.contains(flag)
        if down && !isDown {
            isDown = true
            onDown()
        } else if !down && isDown {
            isDown = false
            onUp()
        }
        return false
    }
}
