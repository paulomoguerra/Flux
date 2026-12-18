import Foundation

/// What a job waits for. Each one is checked again just before it acts, so a record never acts on what it saw long ago.
enum JobTrigger: Codable, Equatable {
    /// A new file in Downloads that is not partly downloaded, whose size stays the same for two checks. `contains` narrows the name.
    case download(contains: String?)
    /// A running app that has ended. The process is identified by its id and its launch time together, never by the id alone.
    case processEnded(app: String, pid: Int32, launchedAt: Date)
    /// The app in front again after having been in the background.
    case returned(bundleID: String, app: String)
}

/// What a job may do when its trigger holds. There is no free text: only these local actions, each checked again before it runs.
enum JobAction: String, Codable, Equatable {
    /// Say so, and nothing more.
    case none
    /// Open the file that finished downloading, if it still is a plain, safe document in Downloads.
    case openFile
    /// Open the Downloads folder.
    case revealFolder
}

enum JobStatus: String, Codable, Equatable {
    /// Waiting for its trigger.
    case waiting
    /// The trigger happened, it was checked again, and the notice (and any action) went out.
    case done
    case cancelled
    /// The deadline came before the trigger.
    case expired
    /// The trigger happened, but checking it again showed it no longer held. Nothing was done.
    case stale
    /// Flux restarted while the job waited. It never runs again by itself.
    case interrupted
}

struct ProactiveJob: Codable, Equatable, Identifiable {
    var id: Int
    /// What the person asked for, in their words, cut short. It is shown, never run.
    var title: String
    var trigger: JobTrigger
    var action: JobAction
    var status: JobStatus
    var createdAt: Date
    var deadline: Date
    var endedAt: Date?
    /// The launch of Flux that made the job. A job from another launch never fires.
    var launchID: String
    /// The language of the request that made the job: its notice is said in that language, whatever is asked later.
    var pt: Bool = true
}

/// What a request asks a job to wait for, read from words. The app is named, not identified: the caller resolves it.
enum JobSpec: Equatable {
    case download(contains: String?)
    case processEnded(app: String)
    case returned(app: String)
    /// A window that finishes or shows an error. These are watched by the window watch that already exists, not by this engine.
    case windowFinished
    case windowError

    /// Reads "quando o download terminar, abre o arquivo" or "quando o Safari fechar, me avisa". Only the words listed here count.
    /// Returns the trigger and the words after the comma, if there are any.
    static func read(_ text: String) -> (spec: JobSpec, followUp: String?)? {
        let parts = text.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let when = parts[0].replacingOccurrences(of: #"^(?:quando|se|assim que|when|if|once|as soon as)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        let trigger = AutomationText.fold(when)
        let followUp: String? = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
        guard !trigger.isEmpty else { return nil }
        if trigger.range(of: #"\b(?:download|downloads|baixar|baixou|baixado|baixe)\b"#, options: .regularExpression) != nil {
            let quoted = when.range(of: #"[“"«]([^”"»]{1,60})[”"»]"#, options: .regularExpression).map { String(when[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "“”\"«»")) }
            return (.download(contains: quoted.flatMap { $0.isEmpty ? nil : AutomationText.fold($0) }), followUp)
        }
        // The longer alternatives come first, so "voltar para Notes" is not read as "voltar" followed by the name "para Notes".
        if let found = capture(when, #"(?i)^(?:eu )?(?:voltar (?:para|pro|pra|ao|a)|volto (?:para|pro|pra|ao|a)|voltar|volto|return to|back to|back in|i come back to|come back to|i return to) (?:o |a |ao |pro |pra |para o |para a |the )?(.+)$"#) {
            return (.returned(app: name(found)), followUp)
        }
        if trigger.range(of: #"\b(?:janela|tela|window|screen)\b"#, options: .regularExpression) != nil {
            if trigger.range(of: #"\b(?:erro|error|falh\w*|failed|failure)\b"#, options: .regularExpression) != nil { return (.windowError, followUp) }
            if trigger.range(of: #"\b(?:terminar|acabar|finish\w*|done|pronta?|ready|carregar|load\w*|completes?)\b"#, options: .regularExpression) != nil {
                return (.windowFinished, followUp)
            }
            return nil
        }
        if trigger.range(of: #"\b(?:erro|error|falhou|failed)\b"#, options: .regularExpression) != nil { return (.windowError, followUp) }
        if let found = capture(when, #"(?i)^(?:o |a |os |as )?(?:app |aplicativo |programa |processo )?(.+?) (?:fechar|fechou|fecha|sair|saiu|encerrar|encerrou|quit|quits|closes|closed|ends|exits)$"#) {
            return (.processEnded(app: name(found)), followUp)
        }
        return nil
    }

    /// The local action a words-after-the-comma asks for, or nil when it asks for anything else. Free text is never queued.
    static func action(for words: String?, spec: JobSpec) -> JobAction? {
        guard let words, !words.trimmingCharacters(in: .whitespaces).isEmpty else { return JobAction.none }
        let said = AutomationText.fold(words)
        if said.range(of: #"^(?:(?:me )?(?:avisa|avise|avisar|notifica|notifique|fala|fale|diz|diga)(?: pra mim| para mim| me)?|let me know|tell me|notify me|alert me)$"#, options: .regularExpression) != nil {
            return JobAction.none
        }
        guard case .download = spec else { return nil }
        if said.range(of: #"^(?:abre|abra|open|mostra|mostre) (?:o |a |the )?(?:arquivo|file|download|ele|it)$"#, options: .regularExpression) != nil { return .openFile }
        if said.range(of: #"^(?:abre|abra|open|mostra|mostre) (?:a |o |the )?(?:pasta|folder|downloads)(?: de downloads)?$"#, options: .regularExpression) != nil { return .revealFolder }
        return nil
    }

    /// Extensions that run something when opened, or that are not documents. A download with one of these is never opened.
    static let unsafeExtensions: Set<String> = [
        "app", "pkg", "mpkg", "dmg", "iso", "command", "sh", "bash", "zsh", "csh", "ksh", "tcsh", "scpt", "scptd", "applescript", "workflow",
        "terminal", "py", "rb", "pl", "js", "mjs", "jar", "exe", "bat", "cmd", "ps1", "msi", "webloc", "url", "inetloc", "desktop", "plist",
        "profile", "mobileconfig", "kext", "service", "action", "saver", "prefpane", "plugin", "component", "appex", "xpc", "lnk",
        "html", "htm", "xhtml", "svg", "php", "docm", "xlsm", "pptm", "ics",
    ]

    /// A name that may be opened: a visible file that is not partly downloaded and is not something that runs.
    static func openable(_ name: String) -> Bool {
        guard !name.hasPrefix("."), !name.contains("/"), !name.contains(":"), !isPartial(name) else { return false }
        return !unsafeExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Documents and media that only show or play. Anything not listed is offered to the person, never opened by Flux.
    static let documentExtensions: Set<String> = [
        "pdf", "txt", "rtf", "md", "csv", "png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff",
        "mov", "mp4", "m4a", "mp3", "wav", "docx", "xlsx", "pptx", "pages", "numbers", "key", "epub",
    ]

    /// The one case in which Flux opens a download by itself: a known document type that passes `openable`.
    static func safeToOpen(_ name: String) -> Bool {
        openable(name) && documentExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static let partialSuffixes = [".crdownload", ".download", ".part", ".partial", ".tmp"]

    static func isPartial(_ name: String) -> Bool {
        let lower = name.lowercased()
        return partialSuffixes.contains { lower.hasSuffix($0) }
    }

    private static func name(_ found: String) -> String {
        AutomationText.line(found.replacingOccurrences(of: #"^(?:o |a |the )"#, with: "", options: .regularExpression), limit: 60)
    }

    private static func capture(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

/// What the job engine can ask the Mac. The live one reads the workspace and the Downloads folder; tests give their own.
@MainActor protocol JobWorld: AnyObject {
    func frontBundleID() -> String?
    /// The bundle identifier of an app by its name, when Flux knows it. Nil when the name matches nothing.
    func bundleID(named: String) -> String?
    /// The bundle, pid and launch time of a running app, or nil when none runs.
    func runningApp(bundleID: String) -> (pid: Int32, launchedAt: Date)?
    func isRunning(pid: Int32, launchedAt: Date) -> Bool
    /// Names and sizes in Downloads, or nil when the folder cannot be read.
    func downloads() -> [String: Int64]?
    /// Opens one download, but only if it is still that file, with that size, and is safe to open. False when it is not.
    func openDownload(named: String, size: Int64) -> Bool
    /// Opens the Downloads folder. False when it cannot be opened.
    func revealDownloads() -> Bool
}

/// Keeps the proactive jobs: creating them, checking triggers, expiring them and cancelling them. It never starts a job by itself after a restart.
@MainActor final class ProactiveJobs {
    static let maxActive = 5
    static let defaultLifetime: TimeInterval = 2 * 3600
    static let maxLifetime: TimeInterval = 24 * 3600
    /// Ended jobs are kept this long, for "o que aconteceu?", and then removed from the file.
    static let keptAfterEnd: TimeInterval = 7 * 24 * 3600

    enum Creation: Equatable {
        case created(ProactiveJob)
        case tooMany
        case refused(String)
    }

    private(set) var jobs: [ProactiveJob] = []
    private var nextID = 1
    /// Downloads that were already there when a job began, and their last sizes. Kept in memory only: their names are not stored.
    private var baselines: [Int: Set<String>] = [:]
    private var lastSizes: [Int: [String: Int64]] = [:]
    private var wasAway: Set<Int> = []

    /// Where the jobs are written. Nil keeps them in memory only, which is how a person turns memory off.
    var file: URL? { didSet { if file != nil { save() } } }
    let world: JobWorld
    private let clock: () -> Date
    let launchID: String
    var pt = true
    /// Says what happened, in one line.
    var notify: (String) -> Void = { _ in }

    init(file: URL?, world: JobWorld, clock: @escaping () -> Date, launchID: String = UUID().uuidString) {
        self.file = file
        self.world = world
        self.clock = clock
        self.launchID = launchID
        if let file, let data = try? Data(contentsOf: file), data.count <= 256 * 1024,
           let restored = try? JSONDecoder().decode([ProactiveJob].self, from: data) {
            jobs = restored
        }
        // Whatever was waiting when Flux last ran is not waiting any more: nothing runs again on its own.
        let now = clock()
        let interrupted = jobs.indices.filter { jobs[$0].status == .waiting }
        for index in interrupted {
            jobs[index].status = .interrupted
            jobs[index].endedAt = now
        }
        nextID = (jobs.map(\.id).max() ?? 0) + 1
        prune(now: now)
        if !interrupted.isEmpty { save() }
    }

    var active: [ProactiveJob] { jobs.filter { $0.status == .waiting } }

    /// Jobs that wait or were interrupted: the ones a person can still cancel.
    var pending: [ProactiveJob] { jobs.filter { $0.status == .waiting || $0.status == .interrupted } }

    /// The jobs interrupted when Flux started, for one notice.
    var interruptedAtStart: [ProactiveJob] { jobs.filter { $0.status == .interrupted && $0.endedAt.map { abs($0.timeIntervalSince(clock())) < 60 } == true } }

    /// Creates a job for a trigger that is valid now. Words after the comma must be one of the local actions, or the job is refused.
    func create(title: String, trigger: JobTrigger, action: JobAction, lifetime: TimeInterval? = nil) -> Creation {
        guard active.count < Self.maxActive else { return .tooMany }
        let now = clock()
        let span = min(max(lifetime ?? Self.defaultLifetime, 60), Self.maxLifetime)
        switch trigger {
        case .download(let contains):
            if action == .openFile, contains == nil {
                return .refused(pt ? "Para abrir o arquivo, diga o nome dele: “quando o download de relatorio terminar, abre o arquivo”."
                    : "To open the file, say its name: “when the download of report finishes, open the file”.")
            }
            guard let listing = world.downloads() else {
                return .refused(pt ? "Não consigo ver a pasta Downloads. Confira a permissão de arquivos do macOS." : "I can't see the Downloads folder. Check the macOS files permission.")
            }
            baselines[nextID] = Set(listing.keys)
            lastSizes[nextID] = [:]
        case .processEnded(_, let pid, let launchedAt):
            guard world.isRunning(pid: pid, launchedAt: launchedAt) else {
                return .refused(pt ? "Esse app não está aberto agora." : "That app is not open now.")
            }
            guard action == JobAction.none else { return .refused(Self.onlyNoticeText(pt)) }
        case .returned(let bundleID, _):
            guard world.runningApp(bundleID: bundleID) != nil else {
                return .refused(pt ? "Esse app não está aberto agora." : "That app is not open now.")
            }
            guard action == JobAction.none else { return .refused(Self.onlyNoticeText(pt)) }
            wasAway.remove(nextID)
        }
        let job = ProactiveJob(id: nextID, title: AutomationText.line(title, limit: 80), trigger: trigger, action: action,
                               status: .waiting, createdAt: now, deadline: now.addingTimeInterval(span), endedAt: nil, launchID: launchID, pt: pt)
        nextID += 1
        jobs.append(job)
        save()
        return .created(job)
    }

    private static func onlyNoticeText(_ pt: Bool) -> String {
        pt ? "Depois desse evento eu só aviso. Para um download, também posso abrir o arquivo ou a pasta Downloads."
            : "After this event I only tell you. For a download, I can also open the file or the Downloads folder."
    }

    /// Cancels one waiting or interrupted job. Nothing runs for it afterwards.
    @discardableResult
    func cancel(id: Int) -> Bool {
        guard pending.contains(where: { $0.id == id }), let index = jobs.firstIndex(where: { $0.id == id }) else { return false }
        jobs[index].status = .cancelled
        jobs[index].endedAt = clock()
        baselines[id] = nil
        lastSizes[id] = nil
        save()
        return true
    }

    func cancelAll() -> Int {
        let ids = pending.map(\.id)
        ids.forEach { cancel(id: $0) }
        return ids.count
    }

    /// Checks every waiting job once. The facade calls this on a timer; tests call it with a fake clock.
    func tick() {
        let now = clock()
        let language = pt
        defer { pt = language }
        for job in active {
            // Each job speaks the language it was asked in.
            pt = job.pt
            guard now < job.deadline else {
                finish(job.id, .expired, now: now)
                notify(pt ? "“\(job.title)” venceu sem acontecer. Não fiz nada." : "“\(job.title)” expired before it happened. I did nothing.")
                continue
            }
            switch job.trigger {
            case .download(let contains):
                checkDownloads(job, contains: contains)
            case .processEnded(let app, let pid, let launchedAt):
                if !world.isRunning(pid: pid, launchedAt: launchedAt) {
                    fire(job, notice: pt ? "\(app) fechou." : "\(app) has closed.")
                }
            case .returned(let bundleID, let app):
                if world.frontBundleID() != bundleID {
                    wasAway.insert(job.id)
                } else if wasAway.contains(job.id) {
                    fire(job, notice: pt ? "Voltou para \(app)." : "Back in \(app).")
                }
            }
        }
    }

    private func checkDownloads(_ job: ProactiveJob, contains: String?) {
        guard let listing = world.downloads() else { return }
        let known = baselines[job.id] ?? []
        let wanted = contains.map(AutomationText.fold)
        var sizes: [String: Int64] = [:]
        for (name, size) in listing where !known.contains(name) && !name.hasPrefix(".") && !JobSpec.isPartial(name) {
            if let wanted, !AutomationText.fold(name).contains(wanted) { continue }
            sizes[name] = size
        }
        let previous = lastSizes[job.id] ?? [:]
        lastSizes[job.id] = sizes
        // Same size on two checks in a row: the browser has finished writing it.
        let finished = sizes.keys.sorted().filter { previous[$0] == sizes[$0] }
        guard !finished.isEmpty else { return }
        // Several finished at once: which one is meant is not known, so nothing is opened and nothing is picked by name order.
        if finished.count > 1 {
            finish(job.id, .done, now: clock())
            let action = job.action
            notify(pt ? "Terminaram \(finished.count) downloads ao mesmo tempo." + (action == JobAction.none ? "" : " Não abri nenhum: diga qual quer.")
                : "\(finished.count) downloads finished at the same time." + (action == JobAction.none ? "" : " I opened none: say which one you want."))
            return
        }
        guard let size = sizes[finished[0]] else { return }
        fire(job, notice: pt ? "Terminou o download: “\(finished[0])”." : "Download finished: “\(finished[0])”.", download: (finished[0], size))
    }

    /// Checks the trigger again before acting. If it no longer holds, the job becomes stale and nothing runs.
    private func fire(_ job: ProactiveJob, notice: String, download: (name: String, size: Int64)? = nil) {
        guard stillHolds(job, download: download?.name) else {
            finish(job.id, .stale, now: clock())
            notify(pt ? "“\(job.title)” não se confirmou ao checar de novo, então não fiz nada." : "“\(job.title)” no longer held when I checked again, so I did nothing.")
            return
        }
        finish(job.id, .done, now: clock())
        notify(notice + acted(job.action, download: download))
    }

    /// The local action, after its own check. Anything that does not pass says so, and does nothing else.
    private func acted(_ action: JobAction, download: (name: String, size: Int64)?) -> String {
        switch action {
        case .none:
            return ""
        case .openFile:
            guard let download else { return pt ? " Não abri nada." : " I opened nothing." }
            guard JobSpec.safeToOpen(download.name) else {
                return pt ? " Não abri “\(download.name)”: não tenho certeza de que é seguro. Abra você mesmo, ou diga “abre a pasta”."
                    : " I did not open “\(download.name)”: I'm not sure it is safe. Open it yourself, or say “open the folder”."
            }
            guard world.openDownload(named: download.name, size: download.size) else {
                return pt ? " Não abri o arquivo: ele não passou na checagem de segurança, ou mudou desde a última leitura."
                    : " I did not open the file: it did not pass the safety check, or it changed since the last reading."
            }
            return pt ? " Abri o arquivo." : " Opened the file."
        case .revealFolder:
            return world.revealDownloads() ? (pt ? " Abri a pasta Downloads." : " Opened the Downloads folder.")
                : (pt ? " Não consegui abrir a pasta Downloads." : " I could not open the Downloads folder.")
        }
    }

    private func stillHolds(_ job: ProactiveJob, download: String?) -> Bool {
        switch job.trigger {
        case .download:
            guard let download, let listing = world.downloads(), let size = listing[download] else { return false }
            return lastSizes[job.id]?[download] == size
        case .processEnded(_, let pid, let launchedAt):
            return !world.isRunning(pid: pid, launchedAt: launchedAt)
        case .returned(let bundleID, _):
            return world.frontBundleID() == bundleID
        }
    }

    private func finish(_ id: Int, _ status: JobStatus, now: Date) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].status = status
        jobs[index].endedAt = now
        baselines[id] = nil
        lastSizes[id] = nil
        wasAway.remove(id)
        save()
    }

    /// One line per job for a listing: its number, what it waits for and when it ends.
    func describe(_ job: ProactiveJob, pt: Bool) -> String {
        let state: String
        switch job.status {
        case .waiting: state = pt ? "aguardando, até \(Self.clockText(job.deadline))" : "waiting, until \(Self.clockText(job.deadline))"
        case .done: state = pt ? "feita" : "done"
        case .cancelled: state = pt ? "cancelada" : "cancelled"
        case .expired: state = pt ? "venceu" : "expired"
        case .stale: state = pt ? "não se confirmou" : "did not hold"
        case .interrupted: state = pt ? "interrompida quando reiniciei; não repito sozinha" : "interrupted at restart; not repeated by itself"
        }
        return "\(job.id). \(job.title) — \(state)"
    }

    /// Removes ended jobs after `keptAfterEnd`. Waiting jobs are left to their deadline.
    func prune(now: Date) {
        let before = jobs.count
        jobs.removeAll { job in
            guard job.status != .waiting, let ended = job.endedAt else { return false }
            return now.timeIntervalSince(ended) > Self.keptAfterEnd
        }
        if jobs.count != before { save() }
    }

    /// Forgets every job, in memory and in the file. Used when the person clears memory.
    func forgetAll() {
        jobs = []
        baselines = [:]
        lastSizes = [:]
        wasAway = []
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    private func save() {
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(jobs)
            try data.write(to: file, options: .atomic)
        } catch {
            // Nothing is shown from the file: a job that could not be saved still runs until Flux stops.
        }
    }

    private static func clockText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
