import Foundation

/// What the Mac showed while someone taught: an app brought forward, or a click on a control. The live observer makes these and keeps no
/// coordinates, no screen content and no keys; the window title only decides whether the app is private, and is never stored.
enum TeachEvent: Equatable {
    case appActivated(app: String, bundleID: String, windowTitle: String)
    /// `role` and `subrole` are the accessibility names of the control, with or without their "AX" prefix. `label` is its title or description.
    case clicked(app: String, bundleID: String, windowTitle: String, role: String, subrole: String, label: String, ownProcess: Bool)
}

/// The rules teaching depends on, passed in so the state machine never reads the rest of the app.
struct TeachRules: Sendable {
    var isPrivate: @Sendable (_ app: String, _ title: String) -> Bool
    var isTerminal: @Sendable (_ app: String) -> Bool
    var isRisky: @Sendable (_ label: String) -> Bool

    static var none: TeachRules { TeachRules(isPrivate: { _, _ in false }, isTerminal: { _ in false }, isRisky: { _ in false }) }
}

/// One teaching at a time. It only ever holds what it needs to replay: steps and a name. Everything is dropped on discard, on expiry and on private apps.
struct TeachingSession {
    enum Phase: Equatable { case idle, teaching, awaitingName, awaitingSave }

    /// How long a teaching may stay open before it is dropped without being saved.
    static let lifetime: TimeInterval = 10 * 60

    /// Roles a person presses. Text fields are never recorded: what is typed is not a step.
    static let pressRoles: Set<String> = ["Button", "MenuItem", "MenuBarItem", "CheckBox", "RadioButton", "PopUpButton", "Link", "DisclosureTriangle", "Tab"]
    static let fieldRoles: Set<String> = ["TextField", "TextArea", "SearchField", "ComboBox"]

    private(set) var phase: Phase = .idle
    private(set) var name: String?
    private(set) var steps: [TaughtStep] = []
    private(set) var expiresAt = Date.distantPast
    /// How many inputs were left out because they were fields, password fields or nameless controls. Only a count is kept.
    private(set) var leftOut = 0
    private var pt = true
    private let rules: TeachRules

    init(rules: TeachRules = .none) { self.rules = rules }

    var isActive: Bool { phase != .idle }

    /// Opens a teaching, with the app in front as its first step. Refused for private apps and terminals.
    mutating func start(name: String?, front: (app: String, bundleID: String, windowTitle: String), now: Date, pt: Bool) -> String {
        self.pt = pt
        guard phase == .idle else {
            return pt ? "Já estou ensinando. Diga “terminei de ensinar” quando acabar." : "I'm already teaching. Say “done teaching” when you finish."
        }
        guard !rules.isPrivate(front.app, front.windowTitle) else {
            return pt ? "Não ensino com este app aberto: ele é privado. Mude para outro app e diga de novo."
                : "I don't teach with this app open: it is private. Switch to another app and say it again."
        }
        guard !rules.isTerminal(front.app) else {
            return pt ? "Não ensino com terminal, porque lá dá para rodar qualquer comando." : "I don't teach with a terminal, because any command could run there."
        }
        phase = .teaching
        self.name = name.map { AutomationText.line($0, limit: 60) }.flatMap { $0.isEmpty ? nil : $0 }
        steps = [.focus(app: front.app, bundleID: front.bundleID)]
        leftOut = 0
        expiresAt = now.addingTimeInterval(Self.lifetime)
        return pt
            ? "Ensinando agora. Anoto só os cliques em botões e menus e o app em que você está. Não gravo teclas, o que você digita, telas nem posições. Termino com “terminei de ensinar”; paro sozinho em 10 minutos."
            : "Teaching now. I only note clicks on buttons and menus and the app you are in. I don't record keys, what you type, the screen or positions. Say “done teaching” to finish; I stop by myself after 10 minutes."
    }

    /// Notes what the Mac showed. Returns what to say to the person, one line per thing noted or refused.
    mutating func observe(_ event: TeachEvent, now: Date) -> [String] {
        guard phase == .teaching else { return [] }
        if now >= expiresAt {
            return [expire()]
        }
        switch event {
        case .appActivated(let app, let bundleID, let title):
            if rules.isPrivate(app, title) {
                return [stopForPrivate(app)]
            }
            // Coming back to the app already in the skill adds nothing; a new app is a step, so the replay brings it forward first.
            if rules.isTerminal(app) { return [pt ? "Terminal não é anotado." : "Terminals are not noted."] }
            if let last = steps.last, last.bundleID == bundleID || last.app == app { return [] }
            return append(.focus(app: app, bundleID: bundleID), spoken: pt ? "Anotei: trocou para \(app)." : "Noted: switched to \(app).", now: now)
        case .clicked(let app, let bundleID, let title, let role, let subrole, let label, let ownProcess):
            if ownProcess { return [] }
            if rules.isPrivate(app, title) { return [stopForPrivate(app)] }
            if rules.isTerminal(app) { return [pt ? "Terminal não é anotado." : "Terminals are not noted."] }
            let kind = Self.plain(role)
            if subrole.contains("SecureTextField") || kind == "SecureTextField" {
                leftOut += 1
                return [pt ? "Campo de senha: não anoto nada dele." : "Password field: I note nothing from it."]
            }
            if Self.fieldRoles.contains(kind) {
                leftOut += 1
                return [pt ? "Campo de texto: não anoto o que você digita." : "Text field: I don't note what you type."]
            }
            guard Self.pressRoles.contains(kind) else { return [] }
            let said = AutomationText.line(label, limit: 80)
            guard !said.isEmpty else {
                leftOut += 1
                return [pt ? "Controle sem nome: não dá para achar depois, então não anotei." : "Control without a name: it could not be found later, so I did not note it."]
            }
            let step = TaughtStep.press(app: app, bundleID: bundleID, role: kind, label: said)
            if let last = steps.last, last == step { return [] }
            var notes: [String] = []
            // A click in another app than the last step's needs that app in front first, so the replay brings it forward.
            if steps.last?.bundleID != bundleID {
                notes += append(.focus(app: app, bundleID: bundleID), spoken: nil, now: now)
                guard phase == .teaching else { return notes }
            }
            let risky = rules.isRisky(said)
            notes += append(step, spoken: pt ? "Anotei: “\(said)” em \(app)\(risky ? " (ação sensível: pedirei sua confirmação ao repetir)" : "")." : "Noted: “\(said)” in \(app)\(risky ? " (sensitive action: I will ask you to confirm when it is repeated)" : "").", now: now)
            return notes
        }
    }

    /// The end of the teaching, from the person's words. Nothing is saved yet.
    mutating func stop(now: Date) -> String {
        guard phase == .teaching else { return pt ? "Eu não estava ensinando nada." : "I wasn't teaching anything." }
        if now >= expiresAt { return expire() }
        guard steps.count > 1 else {
            phase = .idle
            steps = []
            return pt ? "Não anotei nenhum clique. Descartei o ensino." : "I noted no click. I discarded the teaching."
        }
        return summarize(questionName: name == nil)
    }

    /// The name the person gives the routine, once the summary has been read. It can be changed while waiting for the save, when the name is taken.
    mutating func give(name: String, pt: Bool) -> String? {
        guard phase == .awaitingName || phase == .awaitingSave else { return nil }
        let clean = AutomationText.line(name, limit: 60)
        guard !clean.isEmpty else { return pt ? "Qual nome dou a isso?" : "What name should I give it?" }
        self.name = clean
        phase = .awaitingSave
        return pt ? "Guardo “\(clean)” com \(steps.count) passos? Diga “guarda” para salvar ou “não” para descartar."
            : "Save “\(clean)” with \(steps.count) steps? Say “save it” to keep it or “no” to discard it."
    }

    /// The skill to save, once the person has confirmed. Only available while waiting for that confirmation.
    func confirmed(now: Date) -> TaughtSkill? {
        guard phase == .awaitingSave, let name else { return nil }
        return TaughtSkill(name: name, createdAt: now, steps: steps)
    }

    /// Leaves the session once the skill has been saved, or refused, and forgets the steps.
    mutating func finish() {
        phase = .idle
        name = nil
        steps = []
        leftOut = 0
    }

    /// Drops everything without saving. The person asked, or the session was reset.
    mutating func discard() -> String {
        let was = isActive
        finish()
        guard was else { return pt ? "Não estava ensinando nada." : "I wasn't teaching anything." }
        return pt ? "Descartei o ensino. Nada foi guardado." : "I discarded the teaching. Nothing was saved."
    }

    /// Drops the session when its time runs out. Called on every observation, so no timer is needed for the rule itself.
    mutating func tick(now: Date) -> String? {
        guard phase == .teaching, now >= expiresAt else { return nil }
        return expire()
    }

    /// What is noted so far, for "o que você anotou?" and for a preview.
    func summary(pt: Bool) -> String {
        guard isActive, !steps.isEmpty else { return pt ? "Não tenho nada anotado." : "I have nothing noted." }
        return pt ? "Anotado: " + Self.numbered(steps, pt: true) : "Noted: " + Self.numbered(steps, pt: false)
    }

    private mutating func append(_ step: TaughtStep, spoken: String?, now: Date) -> [String] {
        steps.append(step)
        var notes = spoken.map { [$0] } ?? []
        if steps.count >= TaughtSkill.maxSteps {
            notes.append(summarize(questionName: name == nil))
        }
        return notes
    }

    private mutating func summarize(questionName: Bool) -> String {
        if questionName {
            phase = .awaitingName
            return (pt ? "Aprendi \(steps.count) passos: " : "I learned \(steps.count) steps: ") + Self.numbered(steps, pt: pt)
                + (pt ? " Qual nome dou a isso?" : " What name should I give it?")
        }
        phase = .awaitingSave
        return (pt ? "Aprendi \(steps.count) passos: " : "I learned \(steps.count) steps: ") + Self.numbered(steps, pt: pt)
            + (pt ? " Guardo “\(name ?? "")”? Diga “guarda” ou “não”." : " Save “\(name ?? "")”? Say “save it” or “no”.")
    }

    private mutating func expire() -> String {
        finish()
        return pt ? "O ensino passou de 10 minutos. Descartei o que anotei; nada foi guardado."
            : "The teaching went past 10 minutes. I discarded what I noted; nothing was saved."
    }

    private mutating func stopForPrivate(_ app: String) -> String {
        finish()
        return pt ? "\(app) é um app privado, então parei o ensino e descartei o que anotei. Nada foi guardado."
            : "\(app) is a private app, so I stopped teaching and discarded what I noted. Nothing was saved."
    }

    /// The numbered list a person reads back. Labels are shown as they were seen, quoted and cut short.
    static func numbered(_ steps: [TaughtStep], pt: Bool) -> String {
        steps.enumerated().map { index, step in "\(index + 1). \(step.described(pt: pt))" }.joined(separator: "; ") + "."
    }

    /// The accessibility name without its prefix, so "AXButton" and "Button" are the same.
    static func plain(_ role: String) -> String {
        role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
    }
}
