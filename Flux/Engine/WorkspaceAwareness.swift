import Foundation

/// What Flux knows of the window its job works in, while the live switch is on. It lives in memory for this session and is never
/// written anywhere. Pure: the caller reads the Mac and passes what it saw with the time it saw it, so each rule here is tested
/// with fixed input.
///
/// Three things are kept: the job's window (its focused controls, which fields changed since the last read, a dialog), whether
/// the app in front is one the job did not bring forward (a takeover), and what each app looked like when Flux last left it, so
/// switching back can say where things stood. A private app is reduced to its name before anything is kept.
struct WorkspaceAwareness {
    /// The window as it was when last read. Text fields keep only a digest of their value, never the text.
    struct Reading: Equatable {
        let pid: Int
        let windowID: Int?
        /// Empty for a private app.
        let title: String
        let isPrivate: Bool
        /// Labels of the focused or selected controls.
        let selection: [String]
        /// Labels of the text fields whose value differs from the read before.
        let changed: [String]
        /// A digest of each text field's value, by its label.
        let fieldDigests: [String: Int]
        let dialogOpen: Bool
        let readAt: Date
        /// The revision when it was read. Once Flux acts, the revision moves on and the reading is out of date.
        let revision: Int
    }

    /// One reading as the caller saw it. `fields` maps a text field's label to its value. The values are digested here and not kept.
    struct Observed: Equatable {
        let pid: Int
        let windowID: Int?
        let title: String
        let isPrivate: Bool
        let selection: [String]
        let fields: [String: String]
        let dialogOpen: Bool
    }

    /// How long a reading may be relied on, in seconds, when Flux has not acted since.
    static let freshFor: TimeInterval = 20
    /// How long the last reading of an app stays usable as a baseline once the app was left. It is never said to a model as it was.
    static let rememberedFor: TimeInterval = 600
    /// How long after Flux itself brings an app forward that switch is not counted as the user's.
    static let ownRaiseGrace: TimeInterval = 3
    /// Most labels said in one line, so a long form cannot flood the request.
    static let labelsShown = 6

    private(set) var revision = 0
    private(set) var targetPID: Int?
    private(set) var targetApp = ""
    private(set) var targetIsPrivate = false
    private(set) var reading: Reading?
    /// The last reading of each app that was left, for the apps that are not private.
    private var remembered: [Int: Reading] = [:]
    /// Switches Flux is making itself. A nil pid and bundle is a wildcard for the start of an open.
    private var raised: [(pid: Int?, bundle: String?, at: Date)] = []

    init() {}
    private init(revision: Int) { self.revision = revision }

    /// The job now works in another app or has none. What was read of the old one is kept as a hint, for private apps never.
    mutating func setTarget(pid: Int?, app: String, isPrivate: Bool) {
        guard pid != targetPID else { return }
        if let reading, !reading.isPrivate { remembered[reading.pid] = reading }
        targetPID = pid
        targetApp = app
        targetIsPrivate = isPrivate
        reading = nil
        revision += 1
    }

    /// Flux is about to bring an app forward itself, so a switch to it in the next moments is not the user's. Nil pid and bundle
    /// means any app, for the start of an open whose app is not yet known.
    mutating func expectRaise(pid: Int?, bundle: String?, at now: Date) {
        raised.removeAll { now.timeIntervalSince($0.at) > Self.ownRaiseGrace }
        raised.append((pid, bundle, now))
    }

    /// The app in front changed. True when that is a takeover: the job has already acted, the app is not the job's, and Flux did not
    /// bring it forward itself. Anything else, such as the user switching back to the job's own app, is not.
    mutating func frontChanged(pid: Int, bundle: String?, at now: Date, jobRunning: Bool) -> Bool {
        raised.removeAll { now.timeIntervalSince($0.at) > Self.ownRaiseGrace }
        guard jobRunning, pid != targetPID else { return false }
        let ours = raised.contains { entry in
            (entry.pid == nil && entry.bundle == nil) || entry.pid == pid || (entry.bundle != nil && entry.bundle == bundle)
        }
        return !ours
    }

    /// The job's window was read. A reading for any other app is stale, and ignored. The baseline for "changed" is the last reading of this
    /// window, or, after switching back, the one kept when Flux left it, while it is still recent enough to count.
    mutating func read(_ seen: Observed, at now: Date) {
        guard seen.pid == targetPID else { return }
        guard !seen.isPrivate else {
            reading = Reading(pid: seen.pid, windowID: seen.windowID, title: "", isPrivate: true, selection: [], changed: [],
                              fieldDigests: [:], dialogOpen: seen.dialogOpen, readAt: now, revision: revision)
            return
        }
        let digests = seen.fields.mapValues(Self.digest)
        let kept = remembered[seen.pid].flatMap { now.timeIntervalSince($0.readAt) <= Self.rememberedFor && !$0.isPrivate ? $0 : nil }
        let baseline = reading ?? kept
        let before = baseline.flatMap { $0.pid == seen.pid && $0.windowID == seen.windowID && !$0.isPrivate ? $0 : nil }
        let changed = before.map { old in
            digests.compactMap { label, digest in old.fieldDigests[label].map { $0 != digest } == true ? label : nil }.sorted()
        } ?? []
        reading = Reading(pid: seen.pid, windowID: seen.windowID, title: seen.title, isPrivate: false, selection: seen.selection,
                          changed: changed, fieldDigests: digests, dialogOpen: seen.dialogOpen, readAt: now, revision: revision)
    }

    /// Flux acted. What was read before may no longer be what is on the screen.
    mutating func acted() { revision += 1 }

    /// Forgets everything: the switch was turned off, so nothing it saw may be used any more.
    mutating func reset() { self = WorkspaceAwareness(revision: revision + 1) }

    /// The reading of the job's window, when it is still that window and Flux has not acted since, and it is recent.
    func current(now: Date) -> Reading? {
        guard let reading, reading.pid == targetPID, reading.revision == revision,
              now.timeIntervalSince(reading.readAt) <= Self.freshFor else { return nil }
        return reading
    }

    /// What a request is told about the job's window, or nil when there is nothing live to say. It names what changed, never what the
    /// window says, and nothing at all for a private app: its name alone is said elsewhere. Selected rows say what is selected; they
    /// never say where text goes, and no write is decided from them. A reading kept from an earlier visit is never
    /// said here, only used as the baseline of a fresh read, so no old observation reaches a model.
    func summary(now: Date) -> String? {
        guard targetPID != nil, !targetIsPrivate else { return nil }
        var parts: [String] = []
        if let live = reading, live.pid == targetPID {
            let age = now.timeIntervalSince(live.readAt)
            if live.revision != revision {
                parts.append("Flux acted since this window was read, so what it showed may be out of date. Call find before relying on it.")
            } else if age <= Self.freshFor {
                if !live.selection.isEmpty { parts.append("Selected or focused rows: \(Self.quoted(live.selection)).") }
                if !live.changed.isEmpty { parts.append("Changed since the last read: \(Self.quoted(live.changed)).") }
                if live.dialogOpen { parts.append("A sheet or dialog is open in it.") }
            } else {
                parts.append("Flux last read this window \(Self.ago(age)). Read it again before relying on it.")
            }
        }
        return parts.isEmpty ? nil : "Live: " + parts.joined(separator: " ")
    }

    /// A digest of a value, to tell whether it changed. It is valid only within this run of the app, and the text is not kept.
    static func digest(_ value: String) -> Int {
        var hasher = Hasher()
        hasher.combine(value)
        return hasher.finalize()
    }

    private static func quoted(_ labels: [String]) -> String {
        labels.prefix(labelsShown).map { "“\($0.prefix(60))”" }.joined(separator: ", ")
    }

    private static func ago(_ seconds: TimeInterval) -> String {
        seconds < 90 ? "\(max(1, Int(seconds))) s ago" : "\(Int(seconds / 60)) min ago"
    }
}
