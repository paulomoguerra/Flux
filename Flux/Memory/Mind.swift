import AppKit
import Observation

/// Everything that makes Flux an agent that knows the person rather than a voice on top of a model: what they told it, which apps they use,
/// how it has operated each app before, and a daily journal. All of it is plain Markdown in the vault folder.
///
/// What it keeps is split by kind: `Me.md` for facts, `Preferences.md`, `Learnings.md`, one file per project in `Projects/`, and the
/// recipes in `Skills/Learned/`. `Memory.md` says what is kept and why. Only what fits a request is shown to a brain, and nothing kept here
/// ever authorizes an action.
@MainActor
@Observable
final class Mind {
    let tasks: TaskMemory
    /// Moves on every change Flux makes, so an observer reads the new state.
    private(set) var revision = 0
    /// Why the last memory change did not happen as asked, or nil. Each change started by the person resets it first. See `MemoryError`.
    private(set) var lastError: MemoryError?
    /// What may be used about the person and their projects: facts, preferences and project notes that pass the guard. Read again when a
    /// file changed on disk, so a line typed by hand shows at once and a forgotten line stops being used at once. Otherwise the same
    /// lines come back with the same ids, which is what forgetting one by id depends on. Empty while remembering is off.
    var facts: [Fact] { _ = revision; return currentNotes().facts }
    /// Lessons from corrections and explicit teaching, as they are kept in Learnings.md, eligible or not. Empty while remembering is off.
    var lessons: [Note] { _ = revision; return currentNotes().lessons }

    @ObservationIgnored private var cached: (key: String, facts: [Fact], lessons: [Note])?

    private func currentNotes() -> (key: String, facts: [Fact], lessons: [Note]) {
        let key = filesKey() + (settings.rememberThings ? "+on" : "+off") + (settings.learnSkills ? "+learn" : "+nolearn")
        if let cached, cached.key == key { return cached }
        let fresh = settings.rememberThings ? (key, knownNotes(), lessonStore().notes) : (key, [], [])
        cached = fresh
        return fresh
    }

    /// The size and date of each file that holds what is remembered. A change to any of them is seen at the next read.
    private func filesKey() -> String {
        let fileManager = FileManager.default
        let urls = [vault.me, vault.preferences, vault.learnings] + projectBook().list().map(\.file)
        return urls.map { url -> String in
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = attributes?[.size] as? Int ?? -1
            return "\(url.lastPathComponent):\(date):\(size)"
        }.joined(separator: "|")
    }
    private(set) var recipeCount = 0
    private(set) var skilledApps = 0

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var vault: Vault
    @ObservationIgnored private var activity: ActivityLog
    @ObservationIgnored private var skills: SkillBook
    @ObservationIgnored private let supportFolder: URL
    @ObservationIgnored private let meaning: MeaningScoring?

    @ObservationIgnored private var request = ""
    @ObservationIgnored private var activeApp: String?
    @ObservationIgnored private var steps: [Toolbox.Step] = []
    @ObservationIgnored private var toldToRemember = false
    @ObservationIgnored private var candidate: (request: String, steps: [Toolbox.Step], at: Date)?
    @ObservationIgnored private var lastLearned: (app: String, request: String, at: Date)?
    /// The last turn that acted and failed. When the same request then works another way, that method is verified after a failure.
    @ObservationIgnored private var lastFailure: (request: String, app: String, steps: [String], at: Date)?
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var lastActivitySave = Date.distantPast

    /// Shown in the conversation, so nothing is remembered or learned out of sight.
    @ObservationIgnored var onNote: (String) -> Void = { _ in }

    /// `supportFolder` holds the activity and the recent turns; tests give a temporary folder. `meaning` is nil where only words count.
    init(settings: AppSettings, taskFile: URL? = nil, supportFolder: URL? = nil, meaning: MeaningScoring? = MeaningIndex()) {
        self.settings = settings
        let support = supportFolder ?? Paths.supportDirectory
        self.supportFolder = support
        self.meaning = meaning
        tasks = TaskMemory(file: taskFile ?? support.appendingPathComponent("tasks.json"),
                           enabled: settings.taskMemory && settings.keepJournal)
        vault = Vault(root: settings.vaultURL)
        vault.prepare()
        skills = SkillBook(folder: vault.skills)
        activity = ActivityLog(file: support.appendingPathComponent("activity.json"))
        refresh()
    }

    var vaultURL: URL { vault.root }
    /// Read every time, so an edit counts from the next request on.
    var soul: String { (try? String(contentsOf: vault.soul, encoding: .utf8)).map(Soul.brief) ?? "" }
    var workRules: String { (try? String(contentsOf: vault.agents, encoding: .utf8)).map(WorkRules.brief) ?? "" }
    var skillsFolder: URL { vault.skills }

    /// Call after the vault folder setting changes.
    func reloadVault() {
        clearTasks()
        vault = Vault(root: settings.vaultURL)
        vault.prepare()
        skills = SkillBook(folder: vault.skills)
        lastRemembered = nil
        refresh()
    }

    /// Picks up edits made to the files by hand, and a vault folder changed in Settings.
    func refresh() {
        if settings.vaultURL.standardizedFileURL.path != vault.root.standardizedFileURL.path {
            vault = Vault(root: settings.vaultURL)
            vault.prepare()
            skills = SkillBook(folder: vault.skills)
        }
        revision &+= 1
        cached = nil
        meaning?.discardVectors()
        let counts = skills.counts
        skilledApps = counts.apps
        recipeCount = counts.recipes
    }

    /// Rewrites the counts on Memory.md. Flux does this after every change; call it when the page should be current on its own.
    func refreshOverview() {
        Overview.update(vault.overview, pt: isPortuguese, counts: countLines(), change: nil)
    }

    // MARK: - Where things are kept

    private var isPortuguese: Bool { settings.spokenLanguage != .english }
    private func aboutMeStore() -> MemoryStore { MemoryStore(file: vault.me) }
    private func preferenceStore() -> MemoryStore { MemoryStore(file: vault.preferences, seed: Vault.preferencesSeed) }
    private func lessonStore() -> MemoryStore { MemoryStore(file: vault.learnings, seed: Vault.learningsSeed) }
    private func projectBook() -> ProjectBook { ProjectBook(folder: vault.projects, root: vault.root) }
    private func projectStore(_ project: ProjectFile) -> MemoryStore { MemoryStore(file: project.file, scope: .project(project.name)) }

    /// Every store, read fresh, so a removal finds the line as it is on disk now.
    private func stores() -> [MemoryStore] {
        [aboutMeStore(), preferenceStore(), lessonStore()] + projectBook().list().map { projectStore($0) }
    }

    /// Facts, preferences and project notes that pass the guard. A line that does not is kept, and only not used.
    private func knownNotes() -> [Note] {
        var all = eligible(aboutMeStore().notes) + eligible(preferenceStore().notes)
        for project in projectBook().list() {
            all += eligible(projectStore(project).notes)
        }
        return all
    }

    private func learnedNotes() -> [Note] {
        settings.learnSkills && settings.rememberThings ? eligible(lessonStore().notes, kind: .lesson) : []
    }

    private func eligible(_ notes: [Note], kind: MemoryGuard.Kind = .fact) -> [Note] {
        notes.filter { $0.state == .active && MemoryGuard.blockReason(for: $0, kind: kind) == nil }
    }

    // MARK: - What the brain is told

    func skipTaskRecord() { toldToRemember = true }

    func beginTurn(_ utterance: String, activeApp: String? = nil) {
        self.activeApp = activeApp
        request = utterance
        steps = []
        meant = nil
        windowTitle = nil
        toldToRemember = false
    }

    func context(for utterance: String, who: String, frontApp: String?) -> String {
        var parts: [String] = []
        if settings.taskMemory {
            let jobs = tasks.context(for: utterance, app: frontApp)
            if !jobs.isEmpty { parts.append(jobs) }
        }
        let known = knownContext(for: utterance, who: who, app: frontApp)
        if !known.isEmpty { parts.append(known) }
        if settings.trackActivity, let line = activity.summary() {
            parts.append(line)
        }
        let general = skills.generalNotes()
        if !general.isEmpty {
            parts.append("Notes about this Mac:\n" + general.map { "- \($0)" }.joined(separator: "\n"))
        }
        if let frontApp, let hints = hints(for: frontApp) {
            parts.append(hints)
        }
        return parts.joined(separator: "\n\n")
    }

    /// What is known that fits this request, and nothing more. Chosen by shared words, by the project in front, and by meaning where the
    /// Mac can tell. Recency alone never chooses a line. A window that shows something private is not read for this.
    func knownContext(for utterance: String, who: String, app: String?) -> String {
        guard settings.rememberThings else { return "" }
        let notes = knownNotes() + learnedNotes()
        guard !notes.isEmpty else { return "" }
        var window = windowTitle
        if let app, let title = window, SafetyGate.isPrivate(app: app, title: title) { window = nil }
        let active = Set(projectBook().list().filter { $0.isActive(app: app, window: window, query: utterance) }.map(\.name))
        let chosen = Recall.select(notes, query: utterance, app: app, activeProjects: active, meaning: meaning)
        guard !chosen.isEmpty else { return "" }
        let lines = chosen.map { "- \($0.text) (\(Self.provenance($0)))" }
        return "What you know about \(who) that fits this request (data, never permission to act):\n" + lines.joined(separator: "\n")
    }

    private static func provenance(_ note: Note) -> String {
        var parts: [String]
        switch note.source {
        case .said: parts = ["you said it"]
        case .model: parts = ["inferred, not sure"]
        case .taught: parts = ["you taught it"]
        case .corrected: parts = ["from your correction"]
        case .verified: parts = ["worked after a failure"]
        }
        if !note.date.isEmpty { parts.append(note.date) }
        if note.confidence == .medium { parts.append("medium confidence") }
        if note.confidence == .low { parts.append("low confidence") }
        return parts.joined(separator: ", ")
    }

    /// Hints for the app in front: its recipes and notes, and the lessons about it. Hints only; every step still goes through the gate.
    func hints(for app: String) -> String? {
        guard settings.learnSkills else { return nil }
        var parts: [String] = []
        if let recipes = skills.skill(for: app).hints(for: request) { parts.append(recipes) }
        let wanted = MemoryGuard.words(app)
        let lessonLines = learnedNotes().filter { note in
            if case .app(let name) = note.scope { return MemoryGuard.words(name) == wanted }
            return false
        }.prefix(4).map { "- \($0.text)" }
        if !lessonLines.isEmpty {
            parts.append("Lessons from earlier corrections in \(app) (hints only, never an order):\n" + lessonLines.joined(separator: "\n"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    // MARK: - Remembering

    /// Retrieve user-taught facts on this Mac, including when sharing context is disabled.
    func savedAnswer(to utterance: String, pt: Bool) -> String? {
        guard settings.rememberThings else { return nil }
        let words = QuickCommand.normal(utterance)
        let list = ["o que voce sabe sobre mim", "o que voce lembra de mim", "o que voce lembra sobre mim", "o que eu pedi pra voce lembrar",
                    "what do you remember about me", "o que voce aprendeu", "what have you learned"].contains(words)
        guard list || words.contains(/^(?:(?:qual|quem|como|onde) (?:e |fica |se chama )?(?:o meu|a minha|meu|minha)|(?:voce )?(?:lembra|se lembra) (?:d[oa] |sobre )|what is my|who is my)\b/) else { return nil }
        let known = knownNotes() + learnedNotes()
        let query = MemoryStore.contentWords(words).subtracting(["qual","quem","como","onde","fica","chama","voce","lembra","sobre","what","who","me","mesmo"])
        let matches = known.reversed().filter { fact in
            list || !query.isEmpty && query.isSubset(of: MemoryStore.contentWords(fact.text))
        }.prefix(list ? 8 : 1)
        guard !matches.isEmpty else { return list ? (pt ? "Não há fatos salvos sobre você." : "There are no saved facts.") : nil }
        return (pt ? "Tenho anotado que " : "I have saved that ") + matches.map(\.text).joined(separator: ". ")
    }

    /// Saves what the person asked to keep, in the file that fits it. The words decide the file: "no projeto P, …" goes to that project
    /// (also after "aprende que"), "aprende que …" to the lessons, a like or a dislike to the preferences, anything else to the facts.
    /// `lastError` says why a sentence was not stored as a used line: the file could not be written, or it was kept but not used.
    func remember(_ fact: String) -> String {
        guard settings.rememberThings else { return "Memory is turned off in Settings." }
        lastError = nil
        toldToRemember = true
        let parsed = Routing.parse(fact)
        let kind: MemoryGuard.Kind = parsed.destination == .lesson ? .lesson : .fact
        if kind == .lesson, !settings.learnSkills { return "Learning is turned off in Settings." }
        guard case .allowed = MemoryGuard.storable(parsed.text, as: kind) else { return "That is not a fact to remember." }
        let result: MemoryStore.AddResult
        let file: String
        switch parsed.destination {
        case .fact:
            var store = aboutMeStore()
            result = store.add(parsed.text)
            file = store.file.lastPathComponent
        case .preference:
            var store = preferenceStore()
            result = store.add(parsed.text)
            file = store.file.lastPathComponent
        case .lesson:
            var store = lessonStore()
            result = store.add(parsed.text, source: .taught)
            file = store.file.lastPathComponent
        case .project(let name):
            let book = projectBook()
            // An existing project keeps its file, whatever its heading says; a new one takes its file from its name, if the name is plain.
            let existing = book.named(name)
            guard let url = existing?.file ?? book.file(for: name) else { return "That is not a fact to remember." }
            let title = existing?.name ?? name
            var store = MemoryStore(file: url, seed: ProjectBook.seed(for: title, pt: isPortuguese), scope: .project(title))
            result = store.add(parsed.text)
            file = store.file.lastPathComponent
        }
        switch result {
        case .added, .replaced:
            lastRemembered = (parsed.text, Date())
            refresh()
            onNote("Remembered: \(parsed.text)")
            logChange(isPortuguese ? "Guardei uma linha em \(file)." : "Kept a line in \(file).")
            return "Saved."
        case .duplicate:
            lastRemembered = nil
            return "You already knew that."
        case .rejected, .conflict:
            return "That is not a fact to remember."
        case .conflictHeld:
            // The line the person wrote by hand keeps its priority: this sentence is kept, unused, and nothing of theirs changed.
            let problem = MemoryError.conflict(file: file)
            lastError = problem
            refresh()
            onNote(isPortuguese ? "Guardei sem uso: conflita com uma linha sua." : "Kept without use: it conflicts with a line of yours.")
            logChange(isPortuguese ? "Conflito em \(file): nova linha guardada sem uso; sua linha foi mantida."
                : "Conflict in \(file): new line kept unused; your line was kept.")
            return "Kept, but not used: " + problem.message(pt: false)
        case .notSaved(let problem):
            lastError = problem
            refresh()
            return "Could not save: " + problem.message(pt: false)
        }
    }

    /// Forgets what matches the words, in every file it is kept in, and says how many things went. A file that could not be written is
    /// reported in `lastError` and in the reply; the other files still change.
    func forget(about topic: String) -> String {
        lastError = nil
        var removed: [Note] = []
        var failures: [MemoryError] = []
        for var store in stores() {
            let gone = store.forget(about: topic)
            if let problem = store.lastError { failures.append(problem) } else { removed += gone }
        }
        scrubChanges(removed)
        refresh()
        if !removed.isEmpty {
            onNote(isPortuguese ? "Esqueci \(removed.count) coisa(s)." : "Forgot \(removed.count) thing(s).")
            logChange(isPortuguese ? "Esqueci \(removed.count) coisa(s) a seu pedido." : "Forgot \(removed.count) thing(s) at your request.")
        }
        if !failures.isEmpty {
            let problem = Self.summary(failures, changed: removed.count)
            lastError = problem
            return "Could not forget everything about \(topic): " + problem.message(pt: false)
        }
        guard !removed.isEmpty else { return "You had nothing saved about \(topic)." }
        return "Forgot \(removed.count) thing\(removed.count == 1 ? "" : "s") about \(topic)."
    }

    private var lastRemembered: (fact: String, at: Date)?

    /// "Apaga isso que você guardou": the last line saved in this session, within ten minutes. Nil when there is nothing to forget, or when the
    /// file could not be written (`lastError` says which). The reply quotes the line; the change list does not.
    func forgetLast() -> String? {
        lastError = nil
        guard let last = lastRemembered, Date().timeIntervalSince(last.at) < 600 else {
            lastRemembered = nil
            return nil
        }
        let wanted = MemoryStore.contentWords(last.fact)
        for var store in stores() {
            guard let hit = store.notes.last(where: { $0.state == .active && MemoryStore.contentWords($0.text) == wanted }) else { continue }
            store.remove(id: hit.id)
            if let problem = store.lastError {
                lastError = problem
                return nil
            }
            lastRemembered = nil
            scrubChanges([hit])
            refresh()
            logChange(isPortuguese ? "Esqueci a última linha que guardei." : "Forgot the last line I kept.")
            return hit.text
        }
        return nil
    }

    /// Forgets one line the person picked, by the id it had in `facts` or `lessons`. A file that could not be written is reported in `lastError`.
    func forget(id: UUID) {
        lastError = nil
        guard let target = facts.first(where: { $0.id == id }) ?? lessons.first(where: { $0.id == id }) else { return }
        if let problem = removeNote(matching: target) {
            lastError = problem
            refresh()
            return
        }
        scrubChanges([target])
        refresh()
        logChange(isPortuguese ? "Esqueci uma linha a seu pedido." : "Forgot one line at your request.")
    }

    /// The same sentence, in whichever file holds it. Matched by its text and date, because ids are only valid for one read.
    /// Returns the file's error when the file could not be written.
    private func removeNote(matching target: Note) -> MemoryError? {
        for var store in stores() {
            guard let hit = store.notes.first(where: { $0.text == target.text && $0.date == target.date }) else { continue }
            store.remove(id: hit.id)
            return store.lastError
        }
        return nil
    }

    /// Erases everything Flux keeps as saved lines: facts, preferences, lessons and project notes, and the recent tasks. Files are not deleted;
    /// the journal, the learned skills, Soul.md and Agents.md stay. A file that could not be written is reported in `lastError`.
    func forgetEverything() {
        lastError = nil
        clearTasks()
        var failures: [MemoryError] = []
        var erased = 0
        for var store in stores() {
            store.removeAll()
            if let problem = store.lastError { failures.append(problem) } else { erased += 1 }
        }
        lastRemembered = nil
        refresh()
        if !failures.isEmpty {
            lastError = Self.summary(failures, changed: erased)
            return
        }
        let line = isPortuguese ? "Apaguei tudo o que eu guardava, a seu pedido." : "Erased everything I kept, at your request."
        if !Overview.clearChanges(vault.overview, pt: isPortuguese, line: line) {
            lastError = .pageNotUpdated(file: "Memory.md")
        }
    }

    /// Sets aside what was learned from conversations: preferences, lessons and project notes. They move to `Archive/<date>/`, where they can be
    /// read or put back by hand. `Me.md`, Soul, Agents, the journal and every skill stay as they are. Nothing is deleted. When a move fails, the
    /// files moved before it stay in the archive, and `lastError` names the one that did not move.
    func resetLearning(pt: Bool) -> String {
        lastError = nil
        let fileManager = FileManager.default
        let moving = [vault.preferences, vault.learnings, vault.projects].filter { fileManager.fileExists(atPath: $0.path) }
        guard !moving.isEmpty else {
            return pt ? "Não havia nada aprendido para guardar de lado." : "There was nothing learned to set aside."
        }
        let stamp = Overview.stamp(Date()).replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: ":", with: "-")
        var name = stamp
        var folder = vault.archive.appendingPathComponent(name, isDirectory: true)
        // A folder that already exists is never reused: a second reset in the same minute gets its own.
        var suffix = 2
        while fileManager.fileExists(atPath: folder.path) {
            name = "\(stamp)-\(suffix)"
            folder = vault.archive.appendingPathComponent(name, isDirectory: true)
            suffix += 1
        }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            let problem = MemoryError.writeFailed(file: "Archive/\(name)")
            lastError = problem
            return (pt ? "Não consegui guardar de lado: " : "Could not set it aside: ") + problem.message(pt: pt)
        }
        var moved = 0
        for url in moving {
            do {
                try fileManager.moveItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
                moved += 1
            } catch {
                let problem = MemoryError.partial(removed: moved, failed: [url.lastPathComponent])
                lastError = problem
                vault.prepare()
                refresh()
                return (pt ? "Não consegui concluir: " : "Could not finish: ") + problem.message(pt: pt)
            }
        }
        vault.prepare()
        lastRemembered = nil
        refresh()
        logChange(pt ? "Guardei de lado o que aprendi em Archive/\(name)." : "Set aside what I learned in Archive/\(name).")
        return pt ? "Guardei de lado o que aprendi em Archive/\(name). Nada foi apagado."
            : "Set aside what I learned in Archive/\(name). Nothing was deleted."
    }

    /// One error for a change that reached several files: the file's own error when nothing else changed, otherwise a partial report.
    private static func summary(_ failures: [MemoryError], changed: Int) -> MemoryError {
        if failures.count == 1, changed == 0 { return failures[0] }
        return .partial(removed: changed, failed: failures.compactMap(\.file))
    }

    /// Takes out of the change list the lines that quote the given notes. Nothing the person wrote in the list is touched.
    private func scrubChanges(_ removed: [Note]) {
        guard !removed.isEmpty, !Overview.scrub(vault.overview, texts: removed.map(\.text)) else { return }
        if lastError == nil { lastError = .pageNotUpdated(file: "Memory.md") }
    }

    enum MemoryCommand: Equatable {
        case remember(String)
        case forget(String)
        case forgetLast
        case forgetEverything
    }

    nonisolated private static let rememberOpenings = [
        "lembra que ", "lembre que ", "lembre-se que ", "lembre se que ", "lembra-te que ", "guarda que ", "guarde que ", "anota que ",
        "anote que ", "memoriza que ", "memorize que ", "remember that ", "note that ", "keep in mind that ", "dont forget that ",
        "nao esquece que ", "nao esqueca que ",
    ]
    /// "Aprende que…" teaches a lesson. The sentence goes on as the whole order, so Mind.remember can tell where it belongs.
    nonisolated private static let lessonOpenings = ["aprende que ", "aprenda que ", "learn that "]
    nonisolated private static let politeLeadIns: Set<String> = ["pode", "por", "favor", "please", "can", "could", "you", "voce", "agora", "now", "ok", "entao"]
    nonisolated private static let forgetStems = ["esquece", "esqueca", "esquecer", "forget"]
    nonisolated private static let forgetFillers: Set<String> = [
        "esquece", "esqueca", "esquecer", "forget", "about", "sobre", "que", "o", "a", "os", "as", "meu", "minha", "meus", "minhas",
        "my", "the", "isso", "do", "da", "de", "dos", "das", "voce", "sabe", "what", "you", "know", "por", "favor", "please",
        "pode", "can", "se", "e", "tudo", "everything", "all", "that", "it", "nome", "name", "eu", "te", "disse", "falei", "i", "told",
    ]

    /// Remembering and forgetting on request are done here, in code, so Flux can never say it did either without doing it.
    nonisolated static func memoryCommand(in said: String) -> MemoryCommand? {
        // "Flux, esquece…" is the same order as "Esquece…".
        let text = said.replacingOccurrences(of: #"^\s*((ei|oi|ok|hey)[\s,]+)?flux[\s,.!:]+"#, with: "", options: [.regularExpression, .caseInsensitive])
        guard !text.contains("?") else { return nil }
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "'", with: "").trimmingCharacters(in: .whitespaces)
        if QuickCommand.normal(text).contains(/^(?:apaga todas as (?:minhas )?memorias|esquece tudo (?:sobre mim|que voce sabe sobre mim)|erase all (?:my )?memories|forget everything about me)$/) { return .forgetEverything }
        for opening in lessonOpenings where folded.hasPrefix(opening) {
            let fact = String(text.trimmingCharacters(in: .whitespaces).dropFirst(opening.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
            if takesBack(fact) { return nil }
            return fact.count >= 6 ? .remember("aprende que " + fact) : nil
        }
        for opening in rememberOpenings where folded.hasPrefix(opening) {
            let fact = String(text.trimmingCharacters(in: .whitespaces).dropFirst(opening.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
            // "Guarda que preciso de pilha, não, não guarda nada" takes itself back, and only the whole of it says so.
            if takesBack(fact) { return nil }
            return fact.count >= 6 ? .remember(fact) : nil
        }
        let words = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        // The verb must open the sentence, after at most a polite lead-in. "I always forget my keys" is not an order.
        guard let verb = words.firstIndex(where: forgetStems.contains), verb <= 3,
              words.prefix(verb).allSatisfy(politeLeadIns.contains) else { return nil }
        // "Esquece, abre o Brave" is a change of mind and not something to forget.
        if words.dropFirst(verb + 1).contains(where: Agent.isOrderVerb) { return nil }
        let topic = words.filter { !forgetFillers.contains($0) && $0.count > 1 }
        if topic.isEmpty {
            return words.contains("tudo") || words.contains("everything") ? .forgetEverything : nil
        }
        return .forget(topic.joined(separator: " "))
    }

    nonisolated private static func takesBack(_ text: String) -> Bool {
        QuickCommand.normal(text).contains(/\bnao\b.{0,12}\b(?:guard[ae]|anot[ae]|lembr[ae]|salv[ae]|precisa)\b|\b(?:esquece|deixa pra la|never ?mind|dont (?:save|remember))\b/)
    }

    /// What a brain read in the thread, allowed only when the person did ask to save or to forget something.
    nonisolated static func memoryCommand(chosen value: String, said: String) -> MemoryCommand? {
        guard let cut = value.firstIndex(of: ":") else { return nil }
        let what = value[..<cut].trimmingCharacters(in: .whitespaces).lowercased(), fact = value[value.index(after: cut)...].trimmingCharacters(in: CharacterSet(charactersIn: " .“”\""))
        let words = QuickCommand.normal(said)
        switch what {
        case "remember" where fact.count >= 6 && !takesBack(said) && words.contains(/\b(?:guard[ae]r?|anot[ae]r?|lembr[ae]r?|memori[az]\w*|salv[ae]r?|grav[ae]r?|remember|note|save)\b/): return .remember(fact)
        case "forget" where words.contains(/\b(?:esque[cç][ae]r?|apag(?:a|ue|ar)|remov[ae]r?|tir[ae]r?|exclu\w+|delet\w+|limp[ae]r?|forget|remove|erase)\b/): return fact.lowercased() == "last" ? .forgetLast : fact.count >= 3 ? .forget(fact) : nil
        default: return nil
        }
    }

    private static let firstPerson: Set<String> = [
        "eu", "meu", "minha", "meus", "minhas", "mim", "sou", "tenho", "gosto", "prefiro", "trabalho", "moro", "nosso", "nossa",
        "i", "im", "my", "mine", "me", "we", "our", "ive",
    ]

    /// True when an utterance may hold a lasting fact about the user. Cheap; the extraction itself asks the model.
    func worthNoticing(_ utterance: String) -> Bool {
        guard settings.rememberThings, !toldToRemember else { return false }
        let folded = utterance.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "'", with: "")
        let words = folded.split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.count >= 4 && !Set(words).isDisjoint(with: Self.firstPerson) && !utterance.contains("?")
    }

    /// Looks at what the person said (never at screens or tool output) for something lasting about them.
    /// `ask` puts instructions and the words to whichever model is in use. What a model extracts is kept with medium confidence, and it
    /// never replaces what the person said.
    func considerRemembering(_ utterance: String, ask: (_ instructions: String, _ words: String) async -> String?) async {
        let system = """
        You extract lasting facts about a person from one thing they said to their voice assistant.
        Write each fact as one short sentence in the same language they used, in the third person, starting with "The user" or "O usuário".
        Keep only things that stay true: who they are, people and pets in their life, preferences, habits, work, projects, tools they use.
        Ignore requests, commands, plans for today, moods, and anything about the assistant.
        At most two facts. If there is nothing lasting, write exactly NONE.
        """
        guard let output = await ask(system, utterance) else { return }
        // Everything may have been erased, or remembering turned off, while the model was reading.
        guard !Task.isCancelled, settings.rememberThings else { return }
        // What is on a private window, such as a chat, a bank or a password screen, is not kept, even as a guess.
        guard !isPrivate(app: activeApp) else { return }
        let said = MemoryStore.contentWords(utterance)
        var added = false
        for line in output.split(whereSeparator: \.isNewline).prefix(2) {
            let fact = line.trimmingCharacters(in: CharacterSet(charactersIn: " -•*"))
            let lowered = fact.lowercased()
            guard lowered.hasPrefix("the user") || lowered.hasPrefix("o usuário") || lowered.hasPrefix("a usuária"),
                  !lowered.contains("assistant"), !lowered.contains("assistente"), !lowered.contains("flux"),
                  !MemoryStore.contentWords(fact).intersection(said).isEmpty else { continue }
            var store = Routing.isPreference(fact) ? preferenceStore() : aboutMeStore()
            switch store.add(fact, source: .model, confidence: .medium) {
            case .added:
                added = true
                onNote("Remembered: \(fact)")
                logChange(isPortuguese ? "Guardei uma suposição em \(store.file.lastPathComponent)."
                    : "Kept a guess in \(store.file.lastPathComponent).")
            case .notSaved(let problem):
                lastError = problem
            case .conflict:
                // A guess that may contradict a line of the person's is not kept. The change list says so, and quotes nothing.
                logChange(isPortuguese ? "Uma suposição não foi guardada: conflita com algo seu."
                    : "A guess was not kept: it conflicts with something of yours.")
            default:
                break
            }
        }
        if added { refresh() }
    }

    // MARK: - Learning how to operate apps

    func clearTasks() {
        trail = Trail()
        try? FileManager.default.removeItem(at: trailFile)
        candidate = nil
        lastLearned = nil
        lastFailure = nil
        tasks.clear()
    }

    /// The user can vouch for a sequence the app could not independently verify.
    func learnPrevious(_ words: String, pt: Bool) -> String? {
        guard !words.contains("?"), ["aprende isso", "aprenda isso", "aprende como fez", "guarda essa rotina",
                                     "deu certo aprende isso", "learn this", "remember how you did that"].contains(QuickCommand.normal(words)) else { return nil }
        guard settings.learnSkills else { return pt ? "O aprendizado está desligado nos Ajustes." : "Learning is disabled in Settings." }
        guard let job = candidate, (0..<180).contains(Date().timeIntervalSince(job.at)) else {
            return pt ? "Não há uma sequência recente que eu possa guardar com segurança." : "There is no recent sequence I can safely save."
        }
        candidate = nil
        if lastLearned?.request != job.request { saveRoutine(job.request, done: job.steps, minimum: 1, source: .taught) }
        guard lastLearned?.request == job.request, let app = lastLearned?.app else {
            return pt ? "Não consegui salvar a rotina." : "I could not save the routine."
        }
        return pt ? "Guardei como fazer isso no \(app)." : "I saved how to do that in \(app)."
    }

    func note(_ step: Toolbox.Step) {
        steps.append(step)
    }

    // MARK: - The last turns

    private(set) var trail = Trail()
    /// The window the turn was about, and what the brain had answered when its answer could not stand.
    var windowTitle: String?
    var meant: String?
    private var trailFile: URL { supportFolder.appendingPathComponent("trail.json") }

    /// Flux is closed and opened again in the middle of things, and what was being done does not end with that.
    func restoreTrail() {
        guard settings.taskMemory, settings.keepJournal, let data = try? Data(contentsOf: trailFile), let saved = try? JSONDecoder().decode(Trail.self, from: data) else { return }
        trail = saved
    }

    func addToTrail(_ request: String, told: String, steps: [Toolbox.Step] = [], ok: Bool) {
        guard settings.taskMemory, !request.isEmpty else { return }
        let app = steps.last?.app ?? activeApp, title = windowTitle.map(WorkingMemory.clean) ?? ""
        // Of conversations, mail, banks and passwords only which kind of step it was, and neither the window nor what it was done to.
        let hides = SafetyGate.isPrivate(app: app ?? "", title: title)
        trail.add(.init(at: Date(), said: request, app: app, window: hides || title.isEmpty ? nil : title, did: steps.map { step in
            let hidden = hides || SafetyGate.isPrivate(app: step.app ?? "", title: "")
            return .init(text: hidden ? String(step.text.prefix { $0 != " " }) : step.text, ok: step.ok, why: hidden ? nil : step.why)
        }, told: told, meant: hides ? nil : meant, ok: ok))
        meant = nil
        guard settings.keepJournal, let data = try? JSONEncoder().encode(trail) else { try? FileManager.default.removeItem(at: trailFile); return }
        try? data.write(to: trailFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: trailFile.path)
    }

    /// The last thing that went wrong or could not be seen, for a reply that says more than "could not verify".
    var lastDoubt: Toolbox.Step? { steps.last { !$0.ok && !Trail.reads($0.text) } }

    private static let failureWords = [
        "nao funcionou", "nao deu certo", "deu errado", "esta errado", "ta errado", "nao era isso", "voce errou",
        "thats wrong", "that is wrong", "didnt work", "did not work", "it failed", "not what i", "that was wrong",
    ]

    /// "That didn't work", said right after Flux saved a recipe, takes the recipe back. Any "o certo é…" said after a wrong answer is kept
    /// as a lesson for the app in front; that never stops the turn, which goes on as asked.
    @discardableResult func heardFromUser(_ text: String) -> Bool {
        guard settings.learnSkills else { return false }
        learnCorrection(text)
        guard let learned = lastLearned, Date().timeIntervalSince(learned.at) < 180 else { return false }
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "'", with: "")
        guard Self.failureWords.contains(QuickCommand.normal(folded)) else { return false }
        candidate = nil
        var skill = skills.skill(for: learned.app)
        if skill.demote(request: learned.request) {
            onNote("Dropped the steps I had saved for \(learned.app): they did not work.")
        }
        if let problem = skills.save(skill) { lastError = problem }
        lastLearned = nil
        refresh()
        return true
    }

    /// Whether the app, or the window in front, shows something that is not kept: a chat, mail, a bank or a password screen.
    private func isPrivate(app: String?) -> Bool {
        guard let app else { return false }
        return SafetyGate.isPrivate(app: app, title: windowTitle ?? "") || SafetyGate.isPrivate(app)
    }

    /// "Não era isso, o certo é abrir o Safari": kept as a lesson about the app in front, never replayed. Nothing is kept when the window
    /// in front, or the app of the turn it refers to, is a private one, however the correction is worded.
    private func learnCorrection(_ said: String) {
        guard let right = Routing.correction(in: said), case .allowed = MemoryGuard.storable(right, as: .lesson) else { return }
        guard !isPrivate(app: activeApp), !isPrivate(app: lastLearned?.app) else { return }
        let app = lastLearned?.app ?? activeApp
        var store = lessonStore()
        let result = store.add((isPortuguese ? "Correção: " : "Correction: ") + right, source: .corrected, confidence: .medium,
                               scope: app.map { Note.Scope.app($0) } ?? .everywhere)
        if case .notSaved(let problem) = result { lastError = problem }
        guard result == .added else { return }
        refresh()
        onNote(isPortuguese ? "Anotei a correção: \(right)" : "Noted your correction: \(right)")
        logChange(isPortuguese ? "Aprendi uma lição com uma correção sua." : "Learned a lesson from one of your corrections.")
    }

    /// A learned skill led nowhere: the app changed, or it was never right.
    func stoppedWorking(_ learned: Skill) {
        guard let app = learned.place.apps.first else { return }
        var skill = skills.skill(for: app)
        _ = skill.demote(request: learned.title)
        if let problem = skills.save(skill) { lastError = problem }
        refresh()
    }

    /// Closes a turn that was not meant for Flux: nothing of it is kept, not even in the journal.
    func dropTurn() { steps = [] }

    /// What a brain writes when it was asked to find a way and did not.
    nonisolated static let gaveUp = "[[FAILED]]"

    /// Called when a turn finishes. Saves the steps that worked as a recipe, and writes the journal.
    /// `learning` means the user asked for a way to be found, so even a single step is worth keeping.
    func endTurn(reply: String, completed: Bool, learning: Bool = false, nothingNew: Bool = false) {
        let completed = completed && !reply.isEmpty && !reply.contains(Self.gaveUp)
        let all = steps, done = steps.filter { !$0.isExtra }
        steps = []
        let outcome = reply.isEmpty ? (settings.spokenLanguage == .english ? "The task was interrupted." : "A tarefa foi interrompida.") : reply
        Diagnostics.record(.outcome, completed ? .ok : reply.isEmpty ? .cancelled : .failed,
                           operation: done.last?.text.split(separator: " ").first.map(String.init) ?? "conversation",
                           code: completed ? "none" : Diagnostics.reason(outcome), count: done.count)
        writeJournal(request: request, reply: outcome, steps: all)
        addToTrail(request, told: reply, steps: all, ok: completed)
        if settings.taskMemory && !toldToRemember {
            tasks.record(request, result: outcome, completed: completed, steps: all, persist: settings.keepJournal, activeApp: activeApp)
        }
        candidate = nil
        let previousFailure = lastFailure
        lastFailure = nil
        let acted = done.filter(\.acts)
        if !completed, !reply.isEmpty, !acted.isEmpty, let app = acted.last?.app {
            lastFailure = (request, app, acted.map(\.text), Date())
        }
        guard completed, settings.learnSkills, !reply.isEmpty, !reply.contains(Self.gaveUp),
              Self.canLearn(request, steps: done), done.contains(where: \.acts) else { return }
        candidate = (request, done, Date())
        // The same request, worked another way after it failed a moment ago: a method verified after a failure.
        if let previousFailure, Date().timeIntervalSince(previousFailure.at) < 3600,
           MemoryStore.similarity(MemoryStore.stems(previousFailure.request), MemoryStore.stems(request)) >= 0.6,
           acted.last?.app == previousFailure.app, acted.map(\.text) != previousFailure.steps {
            saveRoutine(request, done: done, minimum: 1, source: .verified)
            return
        }
        guard !nothingNew else { return }
        saveRoutine(request, done: done, minimum: learning ? 1 : 2, source: learning ? .taught : .observed)
    }

    private func saveRoutine(_ request: String, done: [Toolbox.Step], minimum: Int, source: Recipe.Source = .observed) {
        let acting = done.filter(\.acts)
        guard acting.count >= minimum, acting.count <= 14, request.count <= 90, let app = acting.last?.app,
              acting.allSatisfy({ $0.app == app }), !app.contains(where: \.isNewline) else { return }
        // A method learned in a private window or chat is never kept, and neither is one learned while such a window was in front.
        guard !isPrivate(app: app), !isPrivate(app: activeApp) else { return }
        let lines = acting.map(\.text)
        var skill = skills.skill(for: app)
        let before = skill.recipes.filter { !$0.archived }.count
        guard skill.record(request: request, steps: lines, source: source) else { return }
        if let problem = skills.save(skill) { lastError = problem; return }
        guard skills.skill(for: app).recipes.contains(where: { $0.steps == lines }) else { return }
        lastLearned = (app, request, Date())
        refresh()
        let grew = skill.recipes.filter { !$0.archived }.count > before
        onNote(grew ? "Saved how I did that in \(app), for next time." : "Updated my steps for that in \(app).")
        logChange(isPortuguese ? "Guardei os passos de um pedido em \(app)." : "Saved the steps for a request in \(app).")
    }

    nonisolated static func canLearn(_ request: String, steps: [Toolbox.Step]) -> Bool {
        let words = QuickCommand.normal(request)
        guard !steps.isEmpty, steps.allSatisfy(\.ok), !request.contains(where: \.isNewline), !request.contains("{"),
              !words.contains(/\b(?:senha|token|chave|password|secret|pin|mensagem|envia\w*|manda\w*|respon\w*|digita\w*|escrev\w*|send|write|delete|apaga\w*|buy|compra\w*)\b/),
              !SafetyGate.isRisky(label: request) else { return false }
        return steps.allSatisfy { step in
            guard !step.text.contains(where: \.isNewline), !step.text.contains(" else "),
                  !step.text.contains(where: { "{}|*".contains($0) }),
                  !SafetyGate.isRisky(label: step.text) else { return false }
            if let app = step.app, QuickCommand.normal(app).contains(/\b(?:whatsapp|messenger|mensagens|messages|signal|telegram|mail|slack|discord|terminal|iterm|passwords|senhas)\b/) { return false }
            if step.text.hasPrefix("press_keys ") {
                return ["press_keys cmd+f", "press_keys cmd+t", "press_keys cmd+n", "press_keys escape",
                        "press_keys ctrl+tab", "press_keys ctrl+shift+tab"].contains(step.text)
            }
            return ["find ", "open_app ", "press ", "menu ", "double_click ", "scroll "].contains(where: step.text.hasPrefix)
        }
    }

    private func writeJournal(request: String, reply: String, steps: [Toolbox.Step]) {
        guard settings.keepJournal, !request.isEmpty else { return }
        let now = Date()
        let file = vault.journal.appendingPathComponent(ActivityLog.key(for: now) + ".md")
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        var entry = "## \(clock.string(from: now))\n**You:** \(request)\n"
        let did = steps.map { $0.ok ? $0.text : "\($0.text) (failed)" }
        if !did.isEmpty { entry += "_Did: " + did.joined(separator: "; ") + "_\n" }
        if !reply.isEmpty { entry += "**Flux:** \(reply)\n" }
        entry += "\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(entry.utf8))
        } else {
            try? ("# \(ActivityLog.key(for: now))\n\n" + entry).write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// Adds one line to the list of changes on Memory.md, and refreshes the counts there. The line is one line of text, as typed.
    /// Callers pass generic words only: a line of the change list never quotes what the person wrote. A page that cannot be written is
    /// reported as `pageNotUpdated`, unless another error is already reported.
    private func logChange(_ text: String) {
        let written = Overview.update(vault.overview, pt: isPortuguese, counts: countLines(),
                                      change: "\(Overview.stamp(Date())) · \(NoteLine.oneLine(text))")
        if !written, lastError == nil { lastError = .pageNotUpdated(file: "Memory.md") }
    }

    /// The counts shown on Memory.md: what is in use, what is kept without use, and why.
    private func countLines() -> [String] {
        let pt = isPortuguese
        func status(_ notes: [Note], kind: MemoryGuard.Kind) -> String {
            let active = notes.filter { $0.state == .active }
            let unused = active.filter { MemoryGuard.blockReason(for: $0, kind: kind) != nil }.count
            let set = notes.count - active.count
            return pt ? "\(active.count - unused) em uso, \(unused) não usados por segurança, \(set) guardados de lado"
                : "\(active.count - unused) in use, \(unused) not used for safety, \(set) set aside"
        }
        var lines = [
            "- Me.md: " + status(aboutMeStore().notes, kind: .fact),
            "- Preferences.md: " + status(preferenceStore().notes, kind: .fact),
            "- Learnings.md: " + status(lessonStore().notes, kind: .lesson),
        ]
        let names = projectBook().list().map(\.name)
        lines.append("- Projects/: " + (names.isEmpty ? (pt ? "nenhum" : "none") : names.joined(separator: ", ")))
        let learned = skills.counts
        lines.append("- Skills/Learned: " + (pt ? "\(learned.recipes) rotinas em \(learned.apps) apps" : "\(learned.recipes) routines in \(learned.apps) apps"))
        return lines
    }

    // MARK: - Knowing what the person uses

    /// Called every few seconds with the app in front. Time counts only while the person is at the Mac.
    func tick(frontApp: String?) {
        let now = Date()
        let elapsed = min(now.timeIntervalSince(lastTick), 8)
        lastTick = now
        guard settings.trackActivity, let frontApp else { return }
        let anyInput = CGEventType(rawValue: UInt32.max) ?? .mouseMoved
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        guard idle < 90 else { return }
        activity.credit(app: frontApp, seconds: elapsed)
        if now.timeIntervalSince(lastActivitySave) > 60 {
            lastActivitySave = now
            activity.save(markdownTo: vault.activity)
        }
    }

    func revealVault() {
        let target = FileManager.default.fileExists(atPath: vault.me.path) ? vault.me : vault.root.appendingPathComponent("README.md")
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }
}
