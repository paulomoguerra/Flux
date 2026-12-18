import Foundation
@testable import Flux

/// Replay hands that record what they were asked to do. No window is read and nothing is pressed on the Mac.
@MainActor final class FakeHands: ReplayHands {
    var focused: [String] = []
    /// The bundle identifier in front. Focusing an app makes it the one in front, as the real hands do.
    var front: String?
    var title = "Página"
    var screen: [ReplayControl]? = []
    var dialog = false
    var pressed: [Int] = []
    var pressResult: PressResult = .done
    var focusWorks = true
    /// Runs at the start of every reading, so a test can change the Mac between two steps.
    var beforeReading: (() -> Void)?

    func focus(bundleID: String, app: String) async -> Bool {
        focused.append(bundleID)
        if focusWorks { front = bundleID }
        return focusWorks
    }

    func reading() async -> ReplayReading? {
        beforeReading?()
        guard let screen else { return nil }
        return ReplayReading(title: title, front: front, controls: screen, dialogOpen: dialog)
    }

    func press(row: Int) async -> PressResult {
        pressed.append(row)
        return pressResult
    }
}

/// A Mac whose facts the test sets: front app, running apps, Downloads and the names of apps.
@MainActor final class FakeWorld: JobWorld {
    var frontQueue: [String?] = []
    var front: String?
    /// Launch time of the running app of each bundle.
    var running: [String: (pid: Int32, launchedAt: Date)] = [:]
    /// Which pids are alive, with the launch time each one has.
    var alive: [Int32: Date] = [:]
    var listing: [String: Int64]? = [:]
    var bundles: [String: String] = [:]
    /// Downloads the world opened, and how many times the Downloads folder was opened.
    var opened: [String] = []
    var openAllowed = true
    var revealed = 0

    func frontBundleID() -> String? {
        if !frontQueue.isEmpty { return frontQueue.removeFirst() }
        return front
    }

    func bundleID(named name: String) -> String? { bundles[name] }

    func runningApp(bundleID: String) -> (pid: Int32, launchedAt: Date)? { running[bundleID] }

    func isRunning(pid: Int32, launchedAt: Date) -> Bool {
        guard let started = alive[pid] else { return false }
        return abs(started.timeIntervalSince(launchedAt)) < 1
    }

    func downloads() -> [String: Int64]? { listing }

    func openDownload(named name: String, size: Int64) -> Bool {
        guard openAllowed else { return false }
        opened.append(name)
        return true
    }

    func revealDownloads() -> Bool {
        revealed += 1
        return true
    }
}

/// A clock the test moves by hand.
final class FakeClock: @unchecked Sendable {
    private(set) var now: Date
    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { now = start }
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    func read() -> Date { now }
}
