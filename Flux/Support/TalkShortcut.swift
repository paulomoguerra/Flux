import AppKit
import Carbon.HIToolbox
import IOKit.hid

/// The key, lone modifier or mouse button the user holds to talk.
enum TalkShortcut: Codable, Hashable {
    /// A key, optionally with modifiers, registered as a Carbon hot key. Needs no permission.
    case keys(keyCode: UInt32, modifiers: UInt32)
    /// A modifier on its own, such as the right Option key or Fn. Seen through an event tap.
    case modifier(keyCode: UInt16)
    /// A volume, brightness or playback key, by its NX_KEYTYPE code. Seen through an event tap, so it also keeps its own job.
    case media(key: Int)
    /// A mouse button other than the left and right ones (2 is the middle button). Seen through an event tap.
    case mouse(button: Int)

    static let standard = TalkShortcut.keys(keyCode: 49, modifiers: UInt32(optionKey))

    /// Keyboard events reach an event tap only with Input Monitoring. Mouse buttons need nothing.
    var needsInputMonitoring: Bool {
        switch self {
        case .modifier, .media: true
        case .keys, .mouse: false
        }
    }

    /// Esc on its own talks, so pressing it twice cannot also mean stop.
    var isEscape: Bool { self == .keys(keyCode: 53, modifiers: 0) }

    /// It is the Stop Everything shortcut too, and talking wins.
    var replacesStop: Bool { self == .keys(keyCode: HotkeyChoice.stop.keyCode, modifiers: HotkeyChoice.stop.modifiers) }

    /// What choosing this shortcut costs, if anything. Any key is allowed; the user only needs to know.
    var sideEffect: String? {
        switch self {
        case .keys(let keyCode, 0) where Self.isMissedElsewhere(keyCode):
            "\(title) only talks to Flux now. It does nothing else in any app until you change this."
        case .keys(_, UInt32(cmdKey)), .keys(_, UInt32(shiftKey)):
            "\(title) only talks to Flux now. It does nothing else in any app until you change this."
        case .keys where replacesStop: "Stop Everything has no shortcut while you use this one. Use the stop button."
        case .modifier(Self.capsLock): "Caps Lock still turns capitals on and off."
        case .media: "\(title) still does its usual job too."
        default: nil
        }
    }

    static let capsLock: UInt16 = 57

    var title: String {
        switch self {
        case .keys(let keyCode, let modifiers): Self.symbols(for: modifiers) + Self.keyName(keyCode)
        case .modifier(let keyCode): Self.modifierNames[keyCode] ?? "Key \(keyCode)"
        case .media(let key): Self.mediaNames[key] ?? "Media key \(key)"
        case .mouse(let button): button == 2 ? "Middle mouse button" : "Mouse button \(button + 1)"
        }
    }

    /// The old fixed choices, kept only to carry a saved choice over.
    static func migrating(_ oldID: String) -> TalkShortcut? {
        let old: [String: TalkShortcut] = [
            "opt-space": .keys(keyCode: 49, modifiers: 0x800), "ctrl-opt-space": .keys(keyCode: 49, modifiers: 0x1800),
            "ctrl-opt-cmd-space": .keys(keyCode: 49, modifiers: 0x1900), "cmd-shift-space": .keys(keyCode: 49, modifiers: 0x300),
            "f5": .keys(keyCode: 96, modifiers: 0), "f19": .keys(keyCode: 80, modifiers: 0),
        ]
        return old[oldID]
    }

    // MARK: - Names

    static let modifierNames: [UInt16: String] = [
        55: "Left ⌘", 54: "Right ⌘", 58: "Left ⌥", 61: "Right ⌥", 59: "Left ⌃", 62: "Right ⌃",
        56: "Left ⇧", 60: "Right ⇧", 63: "Fn", capsLock: "Caps Lock",
    ]

    private static let mediaNames: [Int: String] = [
        0: "Volume Up", 1: "Volume Down", 2: "Brightness Up", 3: "Brightness Down", 7: "Mute", 14: "Eject",
        16: "Play/Pause", 17: "Next Track", 18: "Previous Track", 19: "Fast Forward", 20: "Rewind",
        21: "Keyboard Light Up", 22: "Keyboard Light Down", 23: "Keyboard Light",
    ]

    /// Media keys arrive as a system-defined event with the key and its state packed in `data1`.
    static func mediaKey(subtype: Int16, data1: Int) -> (key: Int, down: Bool, repeated: Bool)? {
        guard subtype == 8 else { return nil }
        let state = (data1 >> 8) & 0xFF
        guard state == 0x0A || state == 0x0B else { return nil }
        return ((data1 >> 16) & 0xFFFF, state == 0x0A, data1 & 1 == 1)
    }

    static func symbols(for carbon: UInt32) -> String {
        var text = ""
        if carbon & UInt32(controlKey) != 0 { text += "⌃" }
        if carbon & UInt32(optionKey) != 0 { text += "⌥" }
        if carbon & UInt32(shiftKey) != 0 { text += "⇧" }
        if carbon & UInt32(cmdKey) != 0 { text += "⌘" }
        return text.isEmpty ? "" : text + " "
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        return carbon
    }

    private static let specialKeys: [UInt32: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 117: "⌦", 53: "Esc", 76: "Enter",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20", 114: "Help", 71: "Clear",
    ]

    /// F keys and Help rarely do anything by themselves in other apps, so nobody misses them.
    private static func isMissedElsewhere(_ keyCode: UInt32) -> Bool {
        !(keyName(keyCode).hasPrefix("F") && keyName(keyCode).count > 1) && keyCode != 114
    }

    static func keyName(_ keyCode: UInt32) -> String {
        if let name = specialKeys[keyCode] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay),
                           0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &characters)
        }
        guard status == noErr, length > 0 else { return "Key \(keyCode)" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

/// Watches keyboard and mouse events the Carbon hot keys cannot see: a lone modifier, a mouse button,
/// and Esc pressed twice. Listen-only, so the events still reach the app they were meant for.
@MainActor
final class InputWatch {
    static let shared = InputWatch()

    var onTalkDown: () -> Void = {}
    var onTalkUp: () -> Void = {}
    /// The modifier was used for a combination, such as ⌥E to type an accent, so it was not meant as the talk key.
    var onTalkCancel: () -> Void = {}
    var onEscapeTwice: () -> Void = {}
    /// The user clicked or typed by hand somewhere other than Flux, with a session on.
    var onHandsOn: () -> Void = {}
    var watchHands = false

    private var shortcut: TalkShortcut?
    private var watchEscape = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var capsLockKeys: IOHIDManager?
    private var held = false
    private var usedInCombination = false
    private var lastEscape = Date.distantPast

    static var hasInputMonitoring: Bool { CGPreflightListenEventAccess() }

    @discardableResult
    static func requestInputMonitoring() -> Bool { CGRequestListenEventAccess() }

    /// `shortcut` is the talk trigger when it is a lone modifier or a mouse button, nil otherwise.
    func configure(shortcut: TalkShortcut?, watchEscape: Bool) {
        follow(shortcut: shortcut, watchEscape: watchEscape)
        rebuild()
    }

    func follow(shortcut: TalkShortcut?, watchEscape: Bool) {
        if case .keys = shortcut { self.shortcut = nil } else { self.shortcut = shortcut }
        self.watchEscape = watchEscape
        held = false
    }

    /// A tap made without permission sees no keys; making it again after the user grants access fixes that.
    func refresh() { rebuild() }

    private func rebuild() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        watchCapsLock(shortcut == .modifier(keyCode: TalkShortcut.capsLock) && Self.hasInputMonitoring)

        var types: [CGEventType] = []
        let keyboard = Self.hasInputMonitoring
        switch shortcut {
        case .modifier: if keyboard { types += [.flagsChanged, .keyDown] }
        case .mouse: types += [.otherMouseDown, .otherMouseUp]
        case .media: if keyboard { types.append(Self.systemDefined) }
        default: break
        }
        if watchEscape, keyboard, !types.contains(.keyDown) { types.append(.keyDown) }
        if watchHands { types.append(.leftMouseDown) }
        if shortcut != nil, types.isEmpty { Trace.note("event watcher needs Input Monitoring") }
        guard !types.isEmpty else { return }
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }

        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let flags = event.flags
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            MainActor.assumeIsolated {
                // A real hand has no process behind it; clicks made by programs do.
                if type == .leftMouseDown {
                    if event.getIntegerValueField(.eventSourceUnixProcessID) == 0 { InputWatch.shared.handClicked(at: event.location) }
                    return
                }
                if type == InputWatch.systemDefined {
                    if let event = NSEvent(cgEvent: event), let media = TalkShortcut.mediaKey(subtype: event.subtype.rawValue, data1: event.data1) {
                        InputWatch.shared.handleMedia(key: media.key, down: media.down, repeated: media.repeated)
                    }
                    return
                }
                InputWatch.shared.handle(type, keyCode: keyCode, button: button, flags: flags, repeated: repeated)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            Trace.note("event watcher refused by macOS")
            return
        }
        Trace.note("event watcher on (keyboard allowed: \(keyboard))")
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
    }

    private func handClicked(at point: CGPoint) {
        // Clicking Flux itself, the pill above all, is not taking over.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let place = NSPoint(x: point.x, y: top - point.y)
        guard !NSApp.windows.contains(where: { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(place) }) else { return }
        onHandsOn()
    }

    /// NX_SYSDEFINED, which Core Graphics has no name for.
    private static let systemDefined = CGEventType(rawValue: 14)!

    func handleMedia(key: Int, down: Bool, repeated: Bool = false) {
        guard case .media(let trigger) = shortcut, key == trigger, down != held, !repeated else { return }
        held = down
        down ? onTalkDown() : onTalkUp()
    }

    /// An event tap sees Caps Lock change state, not the key going down and up. The keyboard itself reports both.
    private func watchCapsLock(_ on: Bool) {
        if let capsLockKeys {
            IOHIDManagerUnscheduleFromRunLoop(capsLockKeys, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(capsLockKeys, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        capsLockKeys = nil
        guard on else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard] as CFDictionary)
        IOHIDManagerSetInputValueMatching(manager, [kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad, kIOHIDElementUsageKey: kHIDUsage_KeyboardCapsLock] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(manager, { _, _, _, value in
            let down = IOHIDValueGetIntegerValue(value) != 0
            MainActor.assumeIsolated { InputWatch.shared.handleCapsLock(down: down) }
        }, nil)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        Trace.note("watching Caps Lock: \(opened == kIOReturnSuccess)")
        capsLockKeys = manager
    }

    func handleCapsLock(down: Bool) {
        guard shortcut == .modifier(keyCode: TalkShortcut.capsLock), down != held else { return }
        held = down
        if down {
            usedInCombination = false
            onTalkDown()
        } else if !usedInCombination {
            onTalkUp()
        }
    }

    func handle(_ type: CGEventType, keyCode: UInt16, button: Int, flags: CGEventFlags, repeated: Bool = false) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged where shortcut == .modifier(keyCode: TalkShortcut.capsLock):
            return
        case .flagsChanged:
            guard case .modifier(let trigger) = shortcut, keyCode == trigger else {
                if held { usedInCombination = true; cancel() }
                return
            }
            let down = Self.isDown(trigger, flags: flags)
            if down, !held {
                held = true
                usedInCombination = false
                onTalkDown()
            } else if !down, held {
                held = false
                if !usedInCombination { onTalkUp() }
            }
        case .keyDown:
            if held, !usedInCombination {
                usedInCombination = true
                cancel()
            }
            if watchEscape, keyCode == 53, !repeated, flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty {
                if Date().timeIntervalSince(lastEscape) < 1 {
                    lastEscape = .distantPast
                    onEscapeTwice()
                } else {
                    lastEscape = Date()
                }
            }
        case .otherMouseDown:
            guard case .mouse(let trigger) = shortcut, button == trigger, !held else { return }
            held = true
            onTalkDown()
        case .otherMouseUp:
            guard case .mouse(let trigger) = shortcut, button == trigger, held else { return }
            held = false
            onTalkUp()
        default:
            break
        }
    }

    private func cancel() {
        guard held else { return }
        onTalkCancel()
    }

    private static func isDown(_ keyCode: UInt16, flags: CGEventFlags) -> Bool {
        if flags.rawValue & 0x207F != 0 || keyCode == 63 { return flags.rawValue & deviceMask(for: keyCode) != 0 }
        // Remote keyboards and automation send the modifier without saying which side it is on.
        let either: CGEventFlags = switch keyCode {
        case 54, 55: .maskCommand
        case 58, 61: .maskAlternate
        case 59, 62: .maskControl
        default: .maskShift
        }
        return flags.contains(either)
    }

    /// The side-specific bit (from IOKit's NX_DEVICE*KEYMASK), so holding the left Option does not hide the right one's release.
    private static func deviceMask(for keyCode: UInt16) -> UInt64 {
        switch keyCode {
        case 59: 0x0001
        case 56: 0x0002
        case 60: 0x0004
        case 55: 0x0008
        case 54: 0x0010
        case 58: 0x0020
        case 61: 0x0040
        case 62: 0x2000
        default: CGEventFlags.maskSecondaryFn.rawValue
        }
    }
}
