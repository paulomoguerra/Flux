import AppKit
import ApplicationServices

/// What teaching needs from an observer. The live one is `TeachingObserver`; the tests feed the same events without any global input.
@MainActor protocol TeachingSource: AnyObject {
    /// Accessibility is on for Flux. Read without asking macOS for it.
    var permitted: Bool { get }
    func start(_ deliver: @escaping (TeachEvent) -> Void) -> Bool
    func stop()
}

/// What the accessibility tree says about the control under a click. Only these fields leave the tree: never the value, which for a field is what is typed.
struct AccessibilityHit: Equatable {
    var app: String
    var bundleID: String
    var windowTitle: String
    /// The accessibility role, with or without its "AX" prefix.
    var role: String
    var subrole: String
    var title: String
    var description: String
    var ownProcess: Bool

    /// The name of the control: its title, or its description when there is no title.
    var label: String { [title, description].first { !$0.isEmpty } ?? "" }
}

/// Watches a person teach: clicks made by hand, and which app is in front. Keys are never watched: there is no key monitor here.
/// A click is turned into the name and role of the control under it, and the position is dropped at once. Nothing is written to disk from here.
@MainActor final class TeachingObserver: TeachingSource {
    private var monitor: Any?
    private var activation: NSObjectProtocol?
    private var deliver: ((TeachEvent) -> Void)?

    /// Accessibility must already be on for Flux. This never asks macOS for it: without it, teaching says so and does not start.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    var permitted: Bool { Self.isTrusted }

    /// The event teaching records for a click. The role keeps its accessibility name; teaching reduces it to the plain role it stores.
    static func event(for hit: AccessibilityHit) -> TeachEvent {
        .clicked(app: hit.app, bundleID: hit.bundleID, windowTitle: hit.windowTitle, role: hit.role, subrole: hit.subrole,
                 label: hit.label, ownProcess: hit.ownProcess)
    }

    var isRunning: Bool { monitor != nil }

    /// Starts only when Accessibility is on. Returns false otherwise, and nothing is watched.
    func start(_ deliver: @escaping (TeachEvent) -> Void) -> Bool {
        guard Self.isTrusted, !isRunning else { return false }
        self.deliver = deliver
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            // A click a program makes has a process behind it; a hand's click has none, the same test the talk shortcut uses.
            guard event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return }
            let point = NSEvent.mouseLocation
            Task { @MainActor [weak self] in self?.clicked(at: point) }
        }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let name = app.localizedName ?? "", bundle = app.bundleIdentifier ?? "", pid = app.processIdentifier
            Task { @MainActor [weak self] in self?.activated(name: name, bundleID: bundle, pid: pid) }
        }
        return monitor != nil
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        monitor = nil
        activation = nil
        deliver = nil
    }

    private func activated(name: String, bundleID: String, pid: pid_t) {
        guard let deliver else { return }
        deliver(.appActivated(app: name, bundleID: bundleID, windowTitle: Self.windowTitle(pid: pid)))
    }

    private func clicked(at point: CGPoint) {
        guard let deliver else { return }
        // Accessibility counts from the top left of the main screen; the event counts from the bottom left.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let place = (x: Float(point.x), y: Float(top - point.y))
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), place.x, place.y, &element) == .success, let element else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        // The title and the description name a control. The value is never read: for a field it is what is typed.
        let hit = AccessibilityHit(
            app: NSRunningApplication(processIdentifier: pid)?.localizedName ?? "",
            bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "",
            windowTitle: Self.windowTitle(pid: pid),
            role: Self.attribute(element, kAXRoleAttribute as CFString) ?? "",
            subrole: Self.attribute(element, kAXSubroleAttribute as CFString) ?? "",
            title: Self.attribute(element, kAXTitleAttribute as CFString) ?? "",
            description: Self.attribute(element, kAXDescriptionAttribute as CFString) ?? "",
            ownProcess: pid == getpid())
        deliver(Self.event(for: hit))
    }

    private static func attribute(_ element: AXUIElement, _ name: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name, &value) == .success else { return nil }
        return value as? String
    }

    /// The title of the app's focused window, for the privacy check only. It is never stored.
    static func windowTitle(pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window,
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return "" }
        return attribute(window as! AXUIElement, kAXTitleAttribute as CFString) ?? ""
    }
}
