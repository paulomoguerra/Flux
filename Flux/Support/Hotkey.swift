import AppKit
import Carbon.HIToolbox

/// System-wide key handlers with both press and release, which is what push-to-talk needs.
/// Carbon hot keys need no extra permission, unlike an event tap.
@MainActor
final class Hotkeys {
    static let shared = Hotkeys()

    private struct Entry {
        var ref: EventHotKeyRef?
        var down: () -> Void
        var up: () -> Void
    }

    private var entries: [UInt32: Entry] = [:]
    private var handlerInstalled = false

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, down: @escaping () -> Void, up: @escaping () -> Void = {}) {
        installHandlerIfNeeded()
        unregister(id: id)
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x464C5558), id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        entries[id] = Entry(ref: ref, down: down, up: up)
        if status == noErr { refused.remove(id) } else { refused.insert(id) }
    }

    /// Keys macOS would not register, usually because another app already holds them.
    private(set) var refused: Set<UInt32> = []

    func unregister(id: UInt32) {
        if let ref = entries[id]?.ref { UnregisterEventHotKey(ref) }
        entries[id] = nil
    }

    private static let systemShortcutNames: [Int: String] = [
        60: "Select the previous input source", 61: "Select next source in Input menu", 64: "Show Spotlight search",
        65: "Show Finder search window", 32: "Mission Control", 33: "Application windows", 36: "Show Desktop",
        79: "Move left a space", 81: "Move right a space", 160: "Show Launchpad", 162: "Show Notification Centre",
        175: "Turn Do Not Disturb on or off", 164: "Dictation",
    ]

    /// macOS's own shortcuts win over an app's hot key without telling it. This looks the chosen key up among the enabled ones.
    static func systemShortcut(keyCode: UInt32, modifiers: UInt32) -> String? {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") else { return nil }
        // Cocoa modifier flags as stored by macOS, mapped to the Carbon masks this app registers with.
        let masks: [(cocoa: Int, carbon: UInt32)] = [(131_072, 0x200), (262_144, 0x1000), (524_288, 0x800), (1_048_576, 0x100)]
        for (key, entry) in all {
            guard let entry = entry as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
                  let value = entry["value"] as? [String: Any], let parameters = value["parameters"] as? [NSNumber],
                  parameters.count >= 3, parameters[1].uint32Value == keyCode else { continue }
            let flags = parameters[2].intValue
            let carbon = masks.reduce(UInt32(0)) { flags & $1.cocoa != 0 ? $0 | $1.carbon : $0 }
            if carbon == modifiers {
                return systemShortcutNames[Int(key) ?? -1] ?? "a system shortcut"
            }
        }
        return nil
    }

    fileprivate func dispatch(id: UInt32, pressed: Bool) {
        guard let entry = entries[id] else { return }
        pressed ? entry.down() : entry.up()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let id = hotKeyID.id
            Task { @MainActor in Hotkeys.shared.dispatch(id: id, pressed: pressed) }
            return noErr
        }, 2, &types, nil, nil)
    }
}
