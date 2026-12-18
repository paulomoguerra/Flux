import AppKit
import Observation

/// Teaching by demonstration, taught skills and proactive jobs behind one entry point. The Conductor calls `handle` before the model and the
/// shortcuts. It answers only the explicit phrases of `AutomationOrders` and `JobSpec`, and returns nil for everything else.
/// A saved skill runs inside the `handle` call that started it, so the turn that owns the call also owns the run: cancelling the turn stops it.
/// Observable, so a host can show whether a teaching is on, how many steps it has and whether a skill is running.
@Observable
@MainActor
final class FluxAutomations {
    /// Says one line to the person about an automation that finished by itself. Nothing is said by default.
    var notify: (String) -> Void = { _ in }
    /// Not used: automation actions are local and checked (see `JobAction`), so no order is queued as text. Kept so the contract holds.
    var perform: (String) -> Void = { _ in }

    private let settings: AppSettings
    private let vault: URL
    private let jobsFile: URL?
    private let hands: ReplayHands
    private let watchWindow: @MainActor (WatchRequest) async -> String
    private let front: @MainActor () -> (app: String, bundleID: String, windowTitle: String)?
    private let observer: TeachingSource?
    /// False in a pinned debug profile: a teaching would observe the real Mac, so it is refused there.
    private let teachingAllowed: Bool
    private let clock: () -> Date
    private var teaching: TeachingSession
    private let jobs: ProactiveJobs
    /// Skills kept for this session only, while memory is off. They are never written anywhere.
    private var sessionSkills: [TaughtSkill] = []
    /// True while a saved skill runs.
    private(set) var isReplaying = false
    /// Set by a stop from the person. The run checks it between steps.
    private var stopRequested = false
    /// A run that stopped before a sensitive control. Its yes is good only for this run, this step and a short time.
    private var waiting: (run: UUID, skill: TaughtSkill, approval: ReplayApproval)?
    private var pt = true
    private var timer: Task<Void, Never>?

    /// True in a debug build pinned to one test app. Then nothing real is observed, read, opened or pressed.
    static var isPinnedDebugProfile: Bool {
        #if DEBUG
        return Toolbox.onlyApp != nil || Paths.profile != nil
        #else
        return false
        #endif
    }

    /// The Conductor's entry point. Live: replays run on a toolbox of their own, window watches go to the existing watcher, and the Mac is observed.
    convenience init(settings: AppSettings, mind: Mind, toolbox: Toolbox) {
        let pinned = Self.isPinnedDebugProfile
        let hands: ReplayHands = pinned ? InertHands() : ToolboxHands()
        let world: JobWorld = pinned ? InertJobWorld() : LiveJobWorld()
        let source: TeachingSource? = pinned ? nil : TeachingObserver()
        self.init(settings: settings, vault: mind.vaultURL,
                  jobsFile: Paths.supportDirectory.appendingPathComponent("Automations", isDirectory: true).appendingPathComponent("jobs.json"),
                  hands: hands, world: world,
                  watchWindow: { request in await toolbox.onWatch(request) },
                  front: Self.frontApp, observer: source, clock: Date.init, teachingAllowed: !pinned)
        startTimer()
    }

    init(settings: AppSettings, vault: URL, jobsFile: URL?, hands: ReplayHands, world: JobWorld,
         watchWindow: @escaping @MainActor (WatchRequest) async -> String,
         front: @escaping @MainActor () -> (app: String, bundleID: String, windowTitle: String)?,
         observer: TeachingSource?, clock: @escaping () -> Date, teachingAllowed: Bool = true) {
        self.settings = settings
        self.vault = vault
        self.jobsFile = jobsFile
        self.hands = hands
        self.watchWindow = watchWindow
        self.front = front
        self.observer = observer
        self.clock = clock
        self.teachingAllowed = teachingAllowed
        teaching = TeachingSession(rules: TeachRules(isPrivate: { SafetyGate.isPrivate(app: $0, title: $1) },
                                                    isTerminal: { SafetyGate.isTerminal($0) },
                                                    isRisky: { SafetyGate.isRisky(label: $0) }))
        // Saved jobs are read only while memory is on; with it off, jobs live in memory and go with the app.
        jobs = ProactiveJobs(file: settings.rememberThings ? jobsFile : nil, world: world, clock: clock)
        jobs.notify = { [weak self] text in self?.notify(text) }
    }

    /// Answers an explicit automation request, or returns nil so the rest of Flux takes it.
    func handle(_ text: String, pt: Bool) async -> String? {
        self.pt = pt
        jobs.pt = pt
        syncMemory()
        tick()
        guard let order = AutomationOrders.read(text) else {
            // "quando o download terminar, me avisa" needs no prefix: the natural form is an automation's, whatever the words around it.
            if let natural = AutomationNatural.read(text) {
                return await createJob(spec: natural.spec, words: natural.words, title: text)
            }
            // While a name or a save is waited for, a short answer is the name. The save still asks for a confirmation after it.
            if teaching.phase == .awaitingName || teaching.phase == .awaitingSave, Self.isShortName(text) {
                return teaching.give(name: text, pt: pt)
            }
            return nil
        }
        switch order {
        case .teachStart(let name):
            return startTeaching(name: name)
        case .teachStop:
            if teaching.phase == .awaitingName || teaching.phase == .awaitingSave {
                return pt ? "Já parei de anotar. Diga o nome, ou “não” para descartar." : "I already stopped noting. Say the name, or “no” to discard."
            }
            guard teaching.isActive else { return pt ? "Eu não estava ensinando nada." : "I wasn't teaching anything." }
            let reply = teaching.stop(now: clock())
            if teaching.phase != .teaching { observer?.stop() }
            return reply
        case .teachCancel:
            observer?.stop()
            return teaching.discard()
        case .teachStatus, .preview:
            // Only a teaching under way has something to report. Idle, "o que você aprendeu?" is a question for the memory, which answers it.
            guard teaching.isActive else { return nil }
            return teaching.summary(pt: pt)
        case .teachHelp:
            return Self.teachingHelp(pt: pt)
        case .yes:
            if teaching.phase == .awaitingSave, let skill = teaching.confirmed(now: clock()) {
                return persist(skill)
            }
            if let pending = waiting { return await resume(pending) }
            return nil
        case .no:
            if teaching.phase == .awaitingSave || teaching.phase == .awaitingName {
                observer?.stop()
                return teaching.discard()
            }
            if isReplaying {
                stopRequested = true
                return pt ? "Parei a habilidade." : "I stopped the skill."
            }
            if waiting != nil {
                waiting = nil
                return pt ? "Certo, não apertei. Nada mais foi feito." : "Okay, I did not press it. Nothing more was done."
            }
            return nil
        case .skillRun(let name):
            guard !teaching.isActive else { return pt ? "Termine o ensino antes de usar uma habilidade." : "Finish the teaching before using a skill." }
            guard !isReplaying else { return pt ? "Já estou executando uma habilidade. Diga “para” para parar." : "I'm already running a skill. Say “stop” to stop it." }
            guard let skill = findSkill(name) else { return missing(name) }
            // A new run starts from its own words: an old yes or an old pause never carries over.
            waiting = nil
            return await runSkill(skill, run: UUID(), from: 0, approval: nil)
        case .skillShow(let name):
            guard let skill = findSkill(name) else { return missing(name) }
            return pt ? "“\(skill.name)”: \(TeachingSession.numbered(skill.steps, pt: true))" : "“\(skill.name)”: \(TeachingSession.numbered(skill.steps, pt: false))"
        case .skillList:
            let names = allSkills().map(\.name)
            guard !names.isEmpty else { return pt ? "Ainda não aprendi nenhuma habilidade." : "I have not been taught any skill yet." }
            return pt ? "Habilidades ensinadas: " + names.joined(separator: ", ") + "." : "Taught skills: " + names.joined(separator: ", ") + "."
        case .skillDelete(let name):
            guard let skill = findSkill(name) else { return missing(name) }
            sessionSkills.removeAll { AutomationText.fold($0.name) == AutomationText.fold(skill.name) }
            if settings.rememberThings { _ = skillStore.delete(named: skill.name) }
            return pt ? "Apaguei “\(skill.name)”." : "Deleted “\(skill.name)”."
        case .jobCreate(let request):
            guard let read = JobSpec.read(request) else { return await createJob(spec: nil, words: nil, title: request) }
            return await createJob(spec: read.spec, words: read.followUp, title: request)
        case .jobList:
            let listed = jobs.pending
            guard !listed.isEmpty else { return pt ? "Não tenho automações pendentes." : "I have no pending automations." }
            return listed.map { jobs.describe($0, pt: pt) }.joined(separator: "; ") + "."
        case .jobCancel(let id):
            if let id {
                return jobs.cancel(id: id) ? (pt ? "Cancelei a automação \(id)." : "Cancelled automation \(id).")
                    : (pt ? "Não achei a automação \(id) pendente." : "I could not find pending automation \(id).")
            }
            let pending = jobs.pending
            if pending.count == 1, let only = pending.first {
                jobs.cancel(id: only.id)
                return pt ? "Cancelei a automação \(only.id)." : "Cancelled automation \(only.id)."
            }
            return pending.isEmpty ? (pt ? "Não tenho automação pendente." : "I have no pending automation.")
                : (pt ? "Tenho mais de uma. Diga o número: " : "I have more than one. Say the number: ") + pending.map { "\($0.id)" }.joined(separator: ", ")
        case .jobCancelAll:
            let count = jobs.cancelAll()
            return count == 0 ? (pt ? "Não tinha automação pendente." : "There was no pending automation.")
                : (pt ? "Cancelei \(count) automação(ões)." : "Cancelled \(count) automation(s).")
        }
    }

    /// What teaching does, in plain words, from the local help. No model answers it: the facts are the ones the code keeps.
    static func teachingHelp(pt: Bool) -> String {
        pt ? "Eu aprendo uma sequência de cliques: você diz “vou te ensinar a publicar no blog”, aperta os botões e itens de menu que quer, e diz “terminei de ensinar”. "
            + "Guardo só o app e o nome de cada controle que você apertou, e só depois da sua confirmação. Não guardo o que você digita, senhas, telas, títulos de janela nem posições, e não observo teclas. "
            + "Preciso da Acessibilidade ligada para o Flux (Ajustes do Sistema › Privacidade e Segurança › Acessibilidade). Paro sozinho em 10 minutos, e também em app privado (Mail, banco, Gmail, senhas) ou em terminal. "
            + "Depois, “usa a habilidade Abrir aba” repete a rotina, e pede sua confirmação antes de qualquer ação sensível, como enviar ou apagar."
            : "I learn a sequence of clicks: say “I'm going to teach you a task”, press the buttons and menu items you want, then say “done teaching”. "
            + "I keep only the app and the name of each control you pressed, and only after you confirm. I don't keep what you type, passwords, screens, window titles or positions, and I don't watch keys. "
            + "Flux needs Accessibility turned on (System Settings › Privacy & Security › Accessibility). I stop by myself after 10 minutes, and also at a private app (Mail, banking, Gmail, passwords) or a terminal. "
            + "Then “run skill Open tab” repeats the routine, and asks you to confirm before a sensitive action, such as sending or deleting."
    }

    /// What the brain may know: names of taught skills and how many things are pending. Never the steps or the labels of controls.
    func context(pt: Bool) -> String {
        var lines: [String] = []
        let names = allSkills().map { AutomationText.line($0.name, limit: 60) }
        if !names.isEmpty {
            lines.append(pt ? "Habilidades ensinadas pelo usuário (só os nomes): " + names.joined(separator: ", ") + "."
                : "Skills the user taught (names only): " + names.joined(separator: ", ") + ".")
        }
        if !jobs.pending.isEmpty {
            lines.append(pt ? "Automações pendentes: \(jobs.pending.count)." : "Pending automations: \(jobs.pending.count).")
        }
        if teaching.isActive {
            lines.append(pt ? "Ensino em andamento: nada é guardado até o usuário confirmar." : "Teaching in progress: nothing is saved until the user confirms.")
        }
        return lines.joined(separator: "\n")
    }

    /// Ends what is in progress, the way `stopEverything` does, but keeps the jobs: the person may still want them. It is the end of a conversation.
    func reset() {
        if teaching.isActive { _ = teaching.discard() }
        observer?.stop()
        if isReplaying { stopRequested = true }
        waiting = nil
        sessionSkills = []
    }

    /// Cancels every teaching, every run and every wait, and every automation. Saved skills stay. Returns what was stopped, in words.
    func stopEverything() -> String {
        var said: [String] = []
        if teaching.isActive {
            observer?.stop()
            said.append(teaching.discard())
        }
        if isReplaying {
            stopRequested = true
            said.append(pt ? "Parei a habilidade em andamento." : "I stopped the running skill.")
        }
        if waiting != nil {
            waiting = nil
            said.append(pt ? "Descartei a confirmação pendente." : "I dropped the pending confirmation.")
        }
        let cancelled = jobs.cancelAll()
        if cancelled > 0 {
            said.append(pt ? "Cancelei \(cancelled) automação(ões)." : "Cancelled \(cancelled) automation(s).")
        }
        return said.isEmpty ? (pt ? "Não tinha nada em andamento." : "Nothing was in progress.") : said.joined(separator: " ")
    }

    /// Forgets what Flux kept when the person clears memory: the automations (in memory and in their file), the skills of this session and the
    /// skills saved in the vault. Only files Flux wrote are deleted. Returns what was removed, in words.
    func clearMemory() -> String {
        _ = stopEverything()
        jobs.forgetAll()
        sessionSkills = []
        var removed = 0
        for skill in skillStore.all() where skillStore.delete(named: skill.name) { removed += 1 }
        return pt ? "Apaguei as automações e \(removed) habilidade(s) ensinadas que eu guardava."
            : "I deleted the automations and \(removed) taught skill(s) I kept."
    }

    /// True while a teaching is being observed, for a host that shows it.
    var isTeaching: Bool { teaching.phase == .teaching }
    /// How many steps the teaching has so far, for a host that shows it.
    var teachingStepCount: Int { teaching.steps.count }
    /// When the teaching ends by itself, for a host that shows it. Only meaningful while `isTeaching`.
    var teachingExpiresAt: Date { teaching.expiresAt }

    /// Checks the time-based rules: the end of a teaching and the jobs. The timer calls it; tests call it with a fake clock.
    func tick() {
        if let message = teaching.tick(now: clock()) {
            observer?.stop()
            notify(message)
        }
        jobs.tick()
    }

    // MARK: - Teaching

    private func startTeaching(name: String?) -> String {
        if teaching.isActive {
            return teaching.start(name: name, front: front() ?? (app: "", bundleID: "", windowTitle: ""), now: clock(), pt: pt)
        }
        guard teachingAllowed else {
            return pt ? "Ensino fica desligado neste modo de teste." : "Teaching is off in this test mode."
        }
        if let observer, !observer.permitted {
            return pt ? "Para ver os cliques preciso da permissão de Acessibilidade do Flux. Conceda em Ajustes do Sistema > Privacidade e Segurança > Acessibilidade e diga de novo."
                : "To see the clicks I need Flux's Accessibility permission. Grant it in System Settings > Privacy & Security > Accessibility and say it again."
        }
        guard let current = front() else {
            return pt ? "Não sei qual app está na frente. Traga o app que você quer ensinar." : "I don't know which app is in front. Bring the app you want to teach to the front."
        }
        let reply = teaching.start(name: name, front: current, now: clock(), pt: pt)
        guard teaching.phase == .teaching else { return reply }
        if let observer, !observer.start({ [weak self] event in self?.observe(event) }) {
            _ = teaching.discard()
            return pt ? "Não consegui começar a observar os cliques. Nada foi anotado." : "I could not start watching the clicks. Nothing was noted."
        }
        return reply
    }

    /// What the observer saw. Internal so the live observer and the tests feed the same path.
    func observe(_ event: TeachEvent) {
        guard teaching.phase == .teaching else { return }
        let notes = teaching.observe(event, now: clock())
        if teaching.phase != .teaching { observer?.stop() }
        notes.forEach { notify($0) }
    }

    /// Saves a confirmed skill: in the vault when memory is on, for this session only when it is off.
    private func persist(_ skill: TaughtSkill) -> String {
        guard settings.rememberThings else {
            sessionSkills.removeAll { AutomationText.fold($0.name) == AutomationText.fold(skill.name) }
            sessionSkills.append(skill)
            teaching.finish()
            return pt ? "A memória está desligada, então guardei “\(skill.name)” só nesta sessão. Some quando eu fechar."
                : "Memory is off, so I kept “\(skill.name)” for this session only. It goes when I close."
        }
        do {
            try skillStore.save(skill)
            teaching.finish()
            return pt ? "Guardei “\(skill.name)” na pasta Ensinadas do vault." : "Saved “\(skill.name)” in the Ensinadas folder of the vault."
        } catch TaughtSkillStore.Failure.exists {
            return pt ? "Já existe uma habilidade chamada “\(skill.name)”. Diga outro nome para guardar." : "There is already a skill named “\(skill.name)”. Say another name to save it."
        } catch {
            return pt ? "Não consegui gravar no vault, então nada foi salvo. Diga “guarda” para tentar de novo."
                : "I could not write to the vault, so nothing was saved. Say “save it” to try again."
        }
    }

    /// Keeps the jobs in the file only while memory is on. Setting the file saves it, so it is set only when it changes.
    private func syncMemory() {
        let wanted: URL? = settings.rememberThings ? jobsFile : nil
        if jobs.file != wanted { jobs.file = wanted }
    }

    private var skillsFolder: URL { vault.appendingPathComponent("Ensinadas", isDirectory: true) }
    private var skillStore: TaughtSkillStore { TaughtSkillStore(folder: skillsFolder) }

    private func allSkills() -> [TaughtSkill] {
        let stored = settings.rememberThings ? skillStore.all() : []
        return stored + sessionSkills.filter { session in !stored.contains { AutomationText.fold($0.name) == AutomationText.fold(session.name) } }
    }

    private func findSkill(_ name: String) -> TaughtSkill? {
        let wanted = AutomationText.fold(name)
        let skills = allSkills()
        if let exact = skills.first(where: { AutomationText.fold($0.name) == wanted }) { return exact }
        let close = skills.filter { AutomationText.fold($0.name).contains(wanted) || wanted.contains(AutomationText.fold($0.name)) }
        return close.count == 1 ? close.first : nil
    }

    private func missing(_ name: String) -> String {
        pt ? "Não tenho uma habilidade chamada “\(name)”. Diga “quais habilidades você aprendeu”."
            : "I have no skill named “\(name)”. Say “what skills have you learned”."
    }

    private static func isShortName(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).count
        return words >= 1 && words <= 6 && !text.contains("?")
    }

    // MARK: - Replay

    /// One run of a skill from `index`, inside the caller's call. Returns what to say.
    private func runSkill(_ skill: TaughtSkill, run: UUID, from index: Int, approval: ReplayApproval?) async -> String {
        isReplaying = true
        stopRequested = false
        defer { isReplaying = false }
        let outcome = await SkillReplay.run(skill.steps, run: run, from: index, approval: approval, clock: clock, hands: hands,
                                            isRisky: { SafetyGate.isRisky(label: $0) },
                                            isPrivate: { SafetyGate.isPrivate(app: $0, title: $1) },
                                            shouldStop: { [weak self] in self?.stopRequested ?? true }, pt: pt,
                                            settle: { _ = try? await Task.sleep(for: .milliseconds(400)) })
        switch outcome {
        case .finished:
            // The whole skill ran, including the steps that ran before a yes; the count is the skill's, not this call's.
            let count = skill.steps.count
            return pt ? "Pronto: “\(skill.name)” feita, \(count) passos." : "Done: “\(skill.name)”, \(count) steps."
        case .waiting(let approval):
            waiting = (run, skill, approval)
            return pt ? "Antes de “\(approval.label)” preciso da sua confirmação, porque é uma ação sensível. Diga “pode” para apertar ou “não” para parar."
                : "Before “\(approval.label)” I need your confirmation, because it is a sensitive action. Say “yes” to press it or “no” to stop."
        case .stopped(_, let reason):
            return reason
        }
    }

    /// The yes for a waiting step. It is good only if it is still the same run and the same step, and it has not expired.
    private func resume(_ pending: (run: UUID, skill: TaughtSkill, approval: ReplayApproval)) async -> String {
        waiting = nil
        guard clock().timeIntervalSince(pending.approval.issued) < ReplayApproval.lifetime else {
            return pt ? "Essa confirmação venceu. Peça de novo: “usa a habilidade \(pending.skill.name)”."
                : "That confirmation expired. Ask again: “run skill \(pending.skill.name)”."
        }
        return await runSkill(pending.skill, run: pending.run, from: pending.approval.index, approval: pending.approval)
    }

    // MARK: - Jobs

    /// One automation request, read to its spec and words already. A nil spec is a trigger that was not understood.
    private func createJob(spec: JobSpec?, words: String?, title: String) async -> String {
        guard let spec else {
            return pt ? "Não entendi o gatilho. Use “quando o download terminar”, “quando o Safari fechar”, “quando voltar ao Safari”, “quando a janela terminar” ou “quando der erro”."
                : "I did not understand the trigger. Use “when the download finishes”, “when Safari closes”, “when I come back to Safari”, “when the window finishes” or “when there is an error”."
        }
        switch spec {
        case .windowFinished, .windowError:
            // Windows are watched by the one watcher that already exists. Nothing is queued after them: a window that changed is not the one asked for.
            guard JobSpec.action(for: words, spec: spec) == JobAction.none else {
                return pt ? "Para janela eu só aviso, sem ação depois. Diga só “automação: quando a janela terminar”."
                    : "For a window I only tell you, with no action after. Say only “automation: when the window finishes”."
            }
            let failing = spec == .windowError
            return await watchWindow(WatchRequest(condition: failing ? .appears("erro") : .finished, followUp: nil, isBare: false, failing: failing))
        case .download(let contains):
            return offer(title: title, trigger: .download(contains: contains), words: words, spec: spec)
        case .processEnded(let app):
            guard let bundle = jobs.world.bundleID(named: app) else { return pt ? "Não conheço o app “\(app)”." : "I don't know the app “\(app)”." }
            guard let running = jobs.world.runningApp(bundleID: bundle) else { return pt ? "“\(app)” não está aberto agora." : "“\(app)” is not open now." }
            return offer(title: title, trigger: .processEnded(app: app, pid: running.pid, launchedAt: running.launchedAt), words: words, spec: spec)
        case .returned(let app):
            guard let bundle = jobs.world.bundleID(named: app) else { return pt ? "Não conheço o app “\(app)”." : "I don't know the app “\(app)”." }
            return offer(title: title, trigger: .returned(bundleID: bundle, app: app), words: words, spec: spec)
        }
    }

    private func offer(title: String, trigger: JobTrigger, words: String?, spec: JobSpec) -> String {
        guard let action = JobSpec.action(for: words, spec: spec) else {
            return pt ? "Não deixo uma ação livre para depois. Depois do evento eu posso só avisar; para um download, também abrir o arquivo (“abre o arquivo”) ou a pasta (“abre a pasta”)."
                : "I don't queue a free action for later. After the event I can only tell you; for a download, also open the file (“open the file”) or the folder (“open the folder”)."
        }
        switch jobs.create(title: title, trigger: trigger, action: action) {
        case .created(let job):
            return pt ? "Automação \(job.id) criada: “\(job.title)”. Aviso quando acontecer." : "Automation \(job.id) created: “\(job.title)”. I'll tell you when it happens."
        case .tooMany:
            return pt ? "Já tenho \(ProactiveJobs.maxActive) automações pendentes. Cancele uma antes." : "I already have \(ProactiveJobs.maxActive) pending automations. Cancel one first."
        case .refused(let why):
            return why
        }
    }

    private func startTimer() {
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private static func frontApp() -> (app: String, bundleID: String, windowTitle: String)? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return (app.localizedName ?? "", app.bundleIdentifier ?? "", TeachingObserver.windowTitle(pid: app.processIdentifier))
    }
}
