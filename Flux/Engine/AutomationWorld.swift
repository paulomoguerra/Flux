import AppKit

/// Replay hands on a toolbox of their own. The Conductor's toolbox keeps its target, rows and snapshot, so a replay never renumbers
/// what a turn of the Conductor is working with. Every step asks for a fresh reading; a press goes through the ordinary gate.
@MainActor final class ToolboxHands: ReplayHands {
    private let toolbox = Toolbox()

    func focus(bundleID: String, app: String) async -> Bool {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, !running.isTerminated else { return false }
        toolbox.aim(at: running)
        running.activate()
        // The app has to be in front, and be the target, before anything is read or pressed in it.
        for _ in 0..<15 {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID {
                return toolbox.target?.pid == Int(running.processIdentifier)
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        return false
    }

    func reading() async -> ReplayReading? {
        guard let screen = await toolbox.read(maxAge: 0) else { return nil }
        // The reading the rows come from is offered as the window the press is checked against. Without it the toolbox refuses a press
        // it cannot place, so the replay stops; with it, the identity check of the non-ordered press still runs on every step.
        await toolbox.offerReading()
        return ReplayReading(title: screen.title, front: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                             controls: screen.controls.map { ReplayControl(row: $0.row, role: $0.role, label: $0.label, enabled: $0.isEnabled) },
                             dialogOpen: screen.controls.contains { ["Sheet", "Dialog", "Alert"].contains($0.role) })
    }

    func press(row: Int) async -> PressResult {
        let outcome = await toolbox.execute("press", ["row": .number(Double(row))])
        if outcome.declined { return .refused(outcome.text) }
        if Toolbox.isFailure(outcome.text) { return .failed(outcome.text) }
        // An effect that could not be checked is not a success: the run stops, so the person can look.
        if outcome.text.hasPrefix("Could not verify") { return .failed("Não consegui confirmar que o aperto deu certo. Parei aqui para você conferir.") }
        return .done
    }
}

/// The Mac as the job engine sees it: the front app, running apps and the Downloads folder. It reads names and sizes only, never file contents.
/// The folder and the opener can be given: the tests use a temporary folder and an opener that only records what it was asked to open.
@MainActor final class LiveJobWorld: JobWorld {
    private let folderOverride: URL?
    private let opener: @MainActor (URL) -> Bool

    init(downloads: URL? = nil, opener: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        folderOverride = downloads
        self.opener = opener
    }

    private var downloadsFolder: URL? { folderOverride ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }

    func frontBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func bundleID(named name: String) -> String? {
        if let known = AppIndex.shared.bundleID(for: name) { return known }
        let wanted = AutomationText.fold(name)
        return NSWorkspace.shared.runningApplications.first { app in
            app.localizedName.map { AutomationText.fold($0) == wanted } == true
        }?.bundleIdentifier
    }

    func runningApp(bundleID: String) -> (pid: Int32, launchedAt: Date)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, !app.isTerminated else { return nil }
        return (app.processIdentifier, app.launchDate ?? .distantPast)
    }

    func isRunning(pid: Int32, launchedAt: Date) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        // A process id can be reused by another app later; the launch time tells them apart.
        guard let started = app.launchDate else { return false }
        return abs(started.timeIntervalSince(launchedAt)) < 1
    }

    func downloads() -> [String: Int64]? {
        guard let folder = downloadsFolder else { return nil }
        let keys: [URLResourceKey] = [.fileSizeKey, .isDirectoryKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        var sizes: [String: Int64] = [:]
        for item in items {
            let values = try? item.resourceValues(forKeys: Set(keys))
            guard values?.isDirectory != true else { continue }
            sizes[item.lastPathComponent] = Int64(values?.fileSize ?? 0)
        }
        return sizes
    }

    /// Opens a download only when the name is a known document, the entry itself is a plain file (not a link, a Finder alias or something
    /// executable), it is directly in Downloads, and its size is the one that was checked. The entry is checked before any path is resolved,
    /// so a link cannot send the open to another file.
    func openDownload(named name: String, size: Int64) -> Bool {
        guard JobSpec.safeToOpen(name), let folder = downloadsFolder else { return false }
        let path = folder.appendingPathComponent(name).path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return false }
        guard (attributes[.type] as? FileAttributeType) == .typeRegular else { return false }
        guard (attributes[.size] as? NSNumber)?.int64Value == size else { return false }
        guard ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o111 == 0 else { return false }
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey, .isExecutableKey]),
              values.isAliasFile != true, values.isSymbolicLink != true, values.isExecutable != true else { return false }
        // A bookmark or alias kept under a document name is a plain file to the entry check: its first bytes are the bookmark's own.
        guard !Self.looksLikeBookmark(url) else { return false }
        return opener(url)
    }

    func revealDownloads() -> Bool {
        guard let folder = downloadsFolder else { return false }
        return opener(folder)
    }

    /// True for a bookmark's data, or when the file cannot be read to find out: an unknown file is never opened.
    private static func looksLikeBookmark(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return true }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4)) ?? Data()
        return head.isEmpty || head == Data("book".utf8)
    }
}

/// Stands in for the Mac while a debug build is pinned to one test app: nothing real is read, watched, opened or pressed.
@MainActor final class InertJobWorld: JobWorld {
    func frontBundleID() -> String? { nil }
    func bundleID(named name: String) -> String? { nil }
    func runningApp(bundleID: String) -> (pid: Int32, launchedAt: Date)? { nil }
    func isRunning(pid: Int32, launchedAt: Date) -> Bool { false }
    func downloads() -> [String: Int64]? { nil }
    func openDownload(named name: String, size: Int64) -> Bool { false }
    func revealDownloads() -> Bool { false }
}

@MainActor final class InertHands: ReplayHands {
    func focus(bundleID: String, app: String) async -> Bool { false }
    func reading() async -> ReplayReading? { nil }
    func press(row: Int) async -> PressResult { .refused("Modo de teste: nada é apertado.") }
}
