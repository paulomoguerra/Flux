import AppKit
import Foundation

/// The switch for live awareness, read from the saved setting. Never on while tests run, nor in the practice app of a gym run, so a test
/// never watches the real Mac.
@MainActor
enum LiveAwareness {
    /// Posted when the setting changes, so the toolbox starts or stops watching at once.
    static let changed = Notification.Name("io.github.paulomoguerra.flux.liveAwarenessChanged")

    static var enabled: Bool {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return false }
        #if DEBUG
        guard Toolbox.onlyApp == nil else { return false }
        #endif
        return AppSettings.store.bool(forKey: "liveAwareness")
    }
}

/// Hears when the user brings another app forward. Notifications only: no screen is read, no key or pointer is captured, and there is
/// no timer. Flux's own process and background helpers are ignored.
@MainActor
final class WorkspaceWatch {
    typealias Handler = (_ pid: Int, _ bundle: String?, _ name: String, _ at: Date) -> Void

    private let handler: Handler
    private var token: NSObjectProtocol?

    init(_ handler: @escaping Handler) { self.handler = handler }

    func start() {
        guard token == nil else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular, app.processIdentifier != me else { return }
            let pid = Int(app.processIdentifier), bundle = app.bundleIdentifier, name = app.localizedName ?? ""
            Task { @MainActor in self?.handler(pid, bundle, name, Date()) }
        }
    }

    func stop() {
        if let token { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        token = nil
    }
}
