import AppKit
import CoreGraphics

/// Things the Mac itself does, reached directly instead of through windows: brightness, dark mode, Wi-Fi, media, lock…
/// Used by skills as `system <what> <how>`.
enum SystemControl {
    /// Returns nil when it worked, or what went wrong.
    static func run(_ what: String, _ how: String) async -> String? {
        let how = how.trimmingCharacters(in: .whitespaces)
        switch what {
        case "brightness": return brightness(how)
        case "dark_mode": return darkMode(how)
        case "wifi": return await shell("/usr/sbin/networksetup", ["-setairportpower", await wifiDevice(), how == "off" ? "off" : "on"])
        case "bluetooth": return bluetooth(how)
        case "lock": return lock()
        case "display_off": return await shell("/usr/bin/pmset", ["displaysleepnow"])
        case "sleep": return await shell("/usr/bin/pmset", ["sleepnow"])
        // Choosing a part of the screen is done in the Mac's own Screenshot app. The whole screen is taken by the toolbox.
        case "screenshot": return await open("file:///System/Applications/Utilities/Screenshot.app")
        case "media": return media(how)
        case "link": return await open(how)
        case "settings": return await open("x-apple.systempreferences:\(how)")
        case "folder": return await MainActor.run { NSWorkspace.shared.open(URL(fileURLWithPath: (how as NSString).expandingTildeInPath)) } ? nil : "there is no such folder"
        case "empty_trash": return await script("tell application \"Finder\" to empty trash")
        case "eject_all": return await MainActor.run { ejectAll() }
        case "hide_others": return await MainActor.run { NSWorkspace.shared.hideOtherApplications(); return nil }
        case "shortcut": return await shell("/usr/bin/shortcuts", ["run", await shortcutID(how)], timeout: 60)
        default: return "there is no system control called \(what)"
        }
    }

    /// How a setting is now, in the words `run` takes, for the few that can be read. Nil for the rest.
    static func current(_ what: String) async -> String? {
        switch what {
        case "brightness":
            guard let get = call(displays, "DisplayServicesGetBrightness", (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self) else { return nil }
            var now: Float = 0
            return get(CGMainDisplayID(), &now) == 0 ? "\(Int((now * 100).rounded()))" : nil
        case "dark_mode":
            return call(skyLight, "SLSGetAppearanceThemeLegacy", (@convention(c) () -> Int32).self).map { $0() == 1 ? "on" : "off" }
        case "bluetooth":
            return call("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", "IOBluetoothPreferenceGetControllerPowerState", (@convention(c) () -> Int32).self).map { $0() == 0 ? "off" : "on" }
        case "wifi":
            guard let result = try? await ProcessRunner.run("/usr/sbin/networksetup", ["-getairportpower", await wifiDevice()], timeout: 5), result.status == 0 else { return nil }
            return result.stdout.hasSuffix("On\n") ? "on" : result.stdout.hasSuffix("Off\n") ? "off" : nil
        default: return nil
        }
    }

    /// By its identifier, because a name with accents does not survive the way to another program.
    static func shortcutID(_ name: String) async -> String {
        guard let result = try? await ProcessRunner.run("/usr/bin/shortcuts", ["list", "--show-identifiers"], timeout: 10), result.status == 0 else { return name }
        return identifier(of: name, in: result.stdout) ?? name
    }

    static func identifier(of name: String, in list: String) -> String? {
        let found = list.split(whereSeparator: \.isNewline).compactMap { $0.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(.+) \(([0-9A-Fa-f-]{36})\)/) }
        return (found.first { $0.1 == name } ?? found.first { AppIndex.fold(String($0.1)) == AppIndex.fold(name) }).map { String($0.2) }
    }

    static func shortcuts() async -> [String] {
        guard let result = try? await ProcessRunner.run("/usr/bin/shortcuts", ["list"], timeout: 10), result.status == 0 else { return [] }
        return result.stdout.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: - Each one

    private static func open(_ address: String) async -> String? {
        guard let url = URL(string: address) else { return "that is not an address" }
        return await MainActor.run { NSWorkspace.shared.open(url) } ? nil : "nothing on this Mac opens \(address)"
    }

    @MainActor private static func ejectAll() -> String? {
        let disks = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsEjectableKey], options: .skipHiddenVolumes) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.volumeIsEjectableKey]))?.volumeIsEjectable == true }
        guard !disks.isEmpty else { return "there is no disk to eject" }
        for disk in disks { do { try NSWorkspace.shared.unmountAndEjectDevice(at: disk) } catch { return error.localizedDescription } }
        return nil
    }

    private static func lock() -> String? {
        guard let lock = call(login, "SACLockScreenImmediate", (@convention(c) () -> Int32).self) else { return "I could not lock the screen" }
        _ = lock()
        return nil
    }

    private static func brightness(_ how: String) -> String? {
        let display = CGMainDisplayID()
        guard let get = call(displays, "DisplayServicesGetBrightness", (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self),
              let set = call(displays, "DisplayServicesSetBrightness", (@convention(c) (UInt32, Float) -> Int32).self) else { return "this display has no brightness control" }
        var now: Float = 0.5
        guard get(display, &now) == 0 else { return "this display has no brightness control" }
        let wanted: Float = switch how {
        case "up": now + 0.15
        case "down": now - 0.15
        case "max": 1
        case "min": 0.05
        default: (Float(how.filter(\.isNumber)) ?? now * 100) / 100
        }
        return set(display, min(1, max(0, wanted))) == 0 ? nil : "the brightness did not change"
    }

    private static func darkMode(_ how: String) -> String? {
        guard let get = call(skyLight, "SLSGetAppearanceThemeLegacy", (@convention(c) () -> Int32).self),
              let set = call(skyLight, "SLSSetAppearanceThemeLegacy", (@convention(c) (Int32) -> Void).self) else { return "I could not change the appearance" }
        set(how == "on" ? 1 : how == "off" ? 0 : 1 - get())
        return nil
    }

    private static func bluetooth(_ how: String) -> String? {
        guard let set = call("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", "IOBluetoothPreferenceSetControllerPowerState", (@convention(c) (Int32) -> Int32).self) else { return "I could not change Bluetooth" }
        _ = set(how == "off" ? 0 : 1)
        return nil
    }

    private static func media(_ how: String) -> String? {
        let commands: [String: Int32] = ["play": 0, "pause": 1, "toggle": 2, "stop": 3, "next": 4, "previous": 5]
        guard let command = commands[how], let send = call("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", "MRMediaRemoteSendCommand", (@convention(c) (Int32, CFDictionary?) -> Bool).self) else { return "I could not reach the player" }
        return send(command, nil) ? nil : "nothing is playing"
    }

    /// Where a picture of the screen is kept, beside those macOS takes.
    static func screenshotFile() -> URL {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Captura \(stamp.string(from: Date())).png")
    }

    private static func wifiDevice() async -> String {
        let list = (try? await ProcessRunner.run("/usr/sbin/networksetup", ["-listallhardwareports"], timeout: 10))?.stdout ?? ""
        let lines = list.split(whereSeparator: \.isNewline).map(String.init)
        guard let at = lines.firstIndex(where: { $0.contains("Wi-Fi") }), at + 1 < lines.count else { return "en0" }
        return lines[at + 1].replacingOccurrences(of: "Device: ", with: "")
    }

    private static func shell(_ tool: String, _ arguments: [String], timeout: TimeInterval = 15) async -> String? {
        guard let result = try? await ProcessRunner.run(tool, arguments, timeout: timeout) else { return "\((tool as NSString).lastPathComponent) did not run" }
        return result.status == 0 ? nil : String((result.stderr.isEmpty ? result.stdout : result.stderr).prefix(160))
    }

    private static func script(_ source: String) async -> String? { await shell("/usr/bin/osascript", ["-e", source], timeout: 60) }

    // MARK: - Functions macOS has and does not publish

    private static let displays = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private static let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private static let login = "/System/Library/PrivateFrameworks/login.framework/login"

    /// Nil when a macOS update took the function away, so a skill fails with words instead of a crash.
    private static func call<F>(_ library: String, _ name: String, _: F.Type) -> F? {
        guard let handle = dlopen(library, RTLD_NOW), let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: F.self)
    }
}
