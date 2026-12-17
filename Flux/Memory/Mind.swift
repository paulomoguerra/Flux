import AppKit
import Observation

/// Everything that makes Flux an agent that knows the person rather than a voice on top of a model:
/// what they told it, which apps they use, how it has operated each app before, and a daily journal.
/// All of it is plain Markdown in the vault folder.
@MainActor
@Observable
final class Mind {
    let tasks: TaskMemory
    private(set) var facts: [Fact] = []
    private(set) var recipeCount = 0
    private(set) var skilledApps = 0

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var vault: Vault
    @ObservationIgnored private var memory: MemoryStore
    @ObservationIgnored private var activity: ActivityLog
    @ObservationIgnored private var skills: SkillBook

    @ObservationIgnored private var request = ""
    @ObservationIgnored private var activeApp: String?
    @ObservationIgnored private var steps: [Toolbox.Step] = []
    @ObservationIgnored private var toldToRemember = false
    @ObservationIgnored private var candidate: (request: String, steps: [Toolbox.Step], at: Date)?
    @ObservationIgnored private var lastLearned: (app: String, request: String, at: Date)?
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var lastActivitySave = Date.distantPast

    /// Shown in the conversation, so nothing is remembered or learned out of sight.
    @ObservationIgnored var onNote: (String) -> Void = { _ in }

    init(settings: AppSettings, taskFile: URL? = nil) {
        self.settings = settings
        tasks = TaskMemory(file: taskFile ?? Paths.supportDirectory.appendingPathComponent("tasks.json"),
                           enabled: settings.taskMemory && settings.keepJournal)
        vault = Vault(root: settings.vaultURL)
        vault.prepare()
        memory = MemoryStore(file: vault.me)
        skills = SkillBook(folder: vault.skills)
        activity = ActivityLog(file: Paths.supportDirectory.appendingPathComponent("activity.json"))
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
        memory = MemoryStore(file: vault.me)
        skills = SkillBook(folder: vault.skills)
        refresh()
    }

    /// Picks up edits made to the files by hand.
    func refresh() {
        memory = MemoryStore(file: vault.me)
        facts = memory.facts
        let counts = skills.counts
        skilledApps = counts.apps
        recipeCount = counts.recipes
    }

    // MARK: - What the brain is told

    func skipTaskRecord() { toldToRemember = true }

    func beginTurn(_ utterance: String, activeApp: String? = nil) {
        self.activeApp = activeApp
        request = utterance
        steps = []
        toldToRemember = false
    }

    func context(for utterance: String, who: String, frontApp: String?) -> String {
        var parts: [String] = []
        if settings.taskMemory {
            let jobs = tasks.context(for: utterance, app: frontApp)
            if !jobs.isEmpty { parts.append(jobs) }
        }
        if settings.rememberThings {
            memory = MemoryStore(file: vault.me)
            let known = memory.relevant(to: utterance)
            if !known.isEmpty {
                parts.append("What you know about \(who), from things they told you before:\n" + known.map { "- \($0.text)" }.joined(separator: "\n"))
            }
        }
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

    func hints(for app: String) -> String? {
        guard settings.learnSkills else { return nil }
        return skills.skill(for: app).hints(for: request)
    }

    // MARK: - Remembering

    /// Retrieve user-taught facts on this Mac, including when sharing context is disabled.
    func savedAnswer(to utterance: String, pt: Bool) -> String? {
        guard settings.rememberThings else { return nil }
        let words = QuickCommand.normal(utterance)
        let list = ["o que voce sabe sobre mim", "o que voce lembra de mim", "o que voce lembra sobre mim", "o que eu pedi pra voce lembrar", "what do you remember about me"].contains(words)
        guard list || words.contains(/^(?:(?:qual|quem|como|onde) (?:e |fica |se chama )?(?:o meu|a minha|meu|minha)|(?:voce )?(?:lembra|se lembra) (?:d[oa] |sobre )|what is my|who is my)\b/) else { return nil }
        memory = MemoryStore(file: vault.me)
        let query = MemoryStore.contentWords(words).subtracting(["qual","quem","como","onde","fica","chama","voce","lembra","sobre","what","who","me","mesmo"])
        let matches = memory.facts.reversed().filter { fact in
            list || !query.isEmpty && query.isSubset(of: MemoryStore.contentWords(fact.text))
        }.prefix(list ? 4 : 1)
        guard !matches.isEmpty else { return list ? (pt ? "Não há fatos salvos sobre você." : "There are no saved facts.") : nil }
        return (pt ? "Tenho anotado que " : "I have saved that ") + matches.map(\.text).joined(separator: ". ")
    }

    func remember(_ fact: String) -> String {
        guard settings.rememberThings else { return "Memory is turned off in Settings." }
        toldToRemember = true
        switch memory.add(fact) {
        case .added:
            facts = memory.facts
            onNote("Remembered: \(fact)")
            return "Saved."
        case .duplicate:
            return "You already knew that."
        case .rejected:
            return "That is not a fact to remember."
        }
    }

    func forget(about topic: String) -> String {
        let removed = memory.forget(about: topic)
        facts = memory.facts
        guard !removed.isEmpty else { return "You had nothing saved about \(topic)." }
        onNote("Forgot: " + removed.map(\.text).joined(separator: " · "))
        return "Forgot \(removed.count) thing\(removed.count == 1 ? "" : "s") about \(topic)."
    }

    func forget(id: UUID) {
        memory.remove(id: id)
        facts = memory.facts
    }

    func forgetEverything() {
        clearTasks()
        memory.removeAll()
        facts = []
    }

    enum MemoryCommand: Equatable {
        case remember(String)
        case forget(String)
        case forgetEverything
    }

    nonisolated private static let rememberOpenings = [
        "lembra que ", "lembre que ", "lembre-se que ", "lembre se que ", "lembra-te que ", "guarda que ", "guarde que ", "anota que ",
        "anote que ", "memoriza que ", "memorize que ", "remember that ", "note that ", "keep in mind that ", "dont forget that ",
        "nao esquece que ", "nao esqueca que ",
    ]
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
        for opening in rememberOpenings where folded.hasPrefix(opening) {
            let fact = String(text.trimmingCharacters(in: .whitespaces).dropFirst(opening.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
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
    /// `ask` puts instructions and the words to whichever model is in use.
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
        let said = MemoryStore.contentWords(utterance)
        for line in output.split(whereSeparator: \.isNewline).prefix(2) {
            let fact = line.trimmingCharacters(in: CharacterSet(charactersIn: " -•*"))
            let lowered = fact.lowercased()
            guard lowered.hasPrefix("the user") || lowered.hasPrefix("o usuário") || lowered.hasPrefix("a usuária"),
                  !lowered.contains("assistant"), !lowered.contains("assistente"), !lowered.contains("flux"),
                  !MemoryStore.contentWords(fact).intersection(said).isEmpty else { continue }
            if memory.add(fact) == .added {
                facts = memory.facts
                onNote("Remembered: \(fact)")
            }
        }
    }

    // MARK: - Learning how to operate apps

    func clearTasks() {
        candidate = nil
        lastLearned = nil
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
        if lastLearned?.request != job.request { saveRoutine(job.request, done: job.steps, minimum: 1) }
        guard lastLearned?.request == job.request, let app = lastLearned?.app else {
            return pt ? "Não consegui salvar a rotina." : "I could not save the routine."
        }
        return pt ? "Guardei como fazer isso no \(app)." : "I saved how to do that in \(app)."
    }

    func note(_ step: Toolbox.Step) {
        steps.append(step)
    }

    private static let failureWords = [
        "nao funcionou", "nao deu certo", "deu errado", "esta errado", "ta errado", "nao era isso", "voce errou",
        "thats wrong", "that is wrong", "didnt work", "did not work", "it failed", "not what i", "that was wrong",
    ]

    /// "That didn't work", said right after Flux saved a recipe, takes the recipe back.
    @discardableResult func heardFromUser(_ text: String) -> Bool {
        guard settings.learnSkills, let learned = lastLearned, Date().timeIntervalSince(learned.at) < 180 else { return false }
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "'", with: "")
        guard Self.failureWords.contains(QuickCommand.normal(folded)) else { return false }
        candidate = nil
        var skill = skills.skill(for: learned.app)
        if skill.demote(request: learned.request) {
            onNote("Dropped the steps I had saved for \(learned.app): they did not work.")
        }
        skills.save(skill)
        lastLearned = nil
        refresh()
        return true
    }

    /// A learned skill led nowhere: the app changed, or it was never right.
    func stoppedWorking(_ learned: Skill) {
        guard let app = learned.place.apps.first else { return }
        var skill = skills.skill(for: app)
        _ = skill.demote(request: learned.title)
        skills.save(skill)
        refresh()
    }

    /// Closes a turn that was not meant for Flux: nothing of it is kept, not even in the journal.
    func dropTurn() { steps = [] }

    /// What a brain writes when it was asked to find a way and did not.
    static let gaveUp = "[[FAILED]]"

    /// Called when a turn finishes. Saves the steps that worked as a recipe, and writes the journal.
    /// `learning` means the user asked for a way to be found, so even a single step is worth keeping.
    func endTurn(reply: String, completed: Bool, learning: Bool = false, nothingNew: Bool = false) {
        let completed = completed && !reply.isEmpty && !reply.contains(Self.gaveUp)
        let done = steps
        steps = []
        let outcome = reply.isEmpty ? (settings.spokenLanguage == .english ? "The task was interrupted." : "A tarefa foi interrompida.") : reply
        Diagnostics.record(.outcome, completed ? .ok : reply.isEmpty ? .cancelled : .failed,
                           operation: done.last?.text.split(separator: " ").first.map(String.init) ?? "conversation",
                           code: completed ? "none" : Diagnostics.reason(outcome), count: done.count)
        writeJournal(request: request, reply: outcome, steps: done)
        if settings.taskMemory && !toldToRemember {
            tasks.record(request, result: outcome, completed: completed, steps: done, persist: settings.keepJournal, activeApp: activeApp)
        }
        candidate = nil
        guard completed, settings.learnSkills, !reply.isEmpty, !reply.contains(Self.gaveUp),
              Self.canLearn(request, steps: done), done.contains(where: \.acts) else { return }
        candidate = (request, done, Date())
        guard !nothingNew else { return }
        saveRoutine(request, done: done, minimum: learning ? 1 : 2)
    }

    private func saveRoutine(_ request: String, done: [Toolbox.Step], minimum: Int) {
        let acting = done.filter(\.acts)
        guard acting.count >= minimum, acting.count <= 14, request.count <= 90, let app = acting.last?.app,
              acting.allSatisfy({ $0.app == app }), !app.contains(where: \.isNewline) else { return }
        let lines = acting.map(\.text)
        var skill = skills.skill(for: app)
        let before = skill.recipes.count
        skill.record(request: request, steps: lines)
        skills.save(skill)
        guard skills.skill(for: app).recipes.contains(where: { $0.steps == lines }) else { return }
        lastLearned = (app, request, Date())
        refresh()
        onNote(skill.recipes.count > before
            ? "Saved how I did that in \(app), for next time."
            : "Updated my steps for that in \(app).")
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
        let did = steps.filter(\.ok).map(\.text)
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
