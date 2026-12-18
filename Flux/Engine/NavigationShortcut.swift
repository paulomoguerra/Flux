import AppKit
import Foundation

/// Navigation plain enough to decide without a model: one scroll, one page back, one tab.
/// It only decides. The executor still finds the pane, checks the recipient and confirms the movement.
/// Anything that is not a single order, whole and with its direction said, returns nil and goes to the brain.
@MainActor
final class NavigationShortcut {
    /// How long "mais um pouco" still refers to the last scroll.
    static let memory: TimeInterval = 15

    /// The numbered page control whose move was confirmed last, by the page address changing. Only a correction made within
    /// `NumberedNavigation.ttl` may use it. The Toolbox sets it where it sees the press.
    static var confirmedNumbered: NumberedNavigation.Memory?

    /// The page as the Toolbox last read it: its window, the hash of its address and when. Set by the Toolbox at each reading that binds a window.
    static var pageNow: NumberedNavigation.Binding?

    private struct Scroll {
        let direction: String
        let pid: Int
        let windowID: Int
        let at: Date
    }
    private var last: Scroll?

    /// `app` may come without a window: only "mais um pouco" depends on one. Any other request makes the previous scroll stale.
    func resolve(_ text: String, app: Toolbox.Target?, now: Date = Date()) -> TerraDecision? {
        guard let said = Self.order(in: text) else { last = nil; return nil }
        if Self.continuations.contains(said) {
            guard let previous = recent(in: app, now: now), app?.windowID == previous.windowID else { return nil }
            return TerraDecision(action: .scroll, value: previous.direction, target: "little")
        }
        last = nil
        guard let app else { return nil }
        if let scroll = Self.scroll(said) { return scroll }
        if app.isWhatsApp, let direction = ChatViewport.explicitDirection(said) {
            return TerraDecision(action: .scroll, value: direction, target: "normal")
        }
        // Outside a browser the same keys do something else: cmd+[ changes the indentation in an editor.
        guard SafetyGate.isBrowser(app.appName), let keys = Self.browserKeys(said) else { return nil }
        return TerraDecision(action: .press_keys, value: keys, target: "")
    }

    /// An app to open, a level for the volume or a control called by its very name. Nobody has to interpret "abre o Safari" or
    /// "clica em Salvar" when there is one Safari and one Salvar.
    static func plain(_ text: String, apps: (String) -> String?, screen: () async -> Screen?) async -> TerraDecision? {
        // "eu pedi a três" after a confirmed "Página 2" presses "Página 3". It is decided before any other reading of the request.
        if let correction = await numberedCorrection(text, screen: screen, now: Date()) { return correction }
        // "Com o mouse" asks for the pointer, which is a brain's.
        guard order(in: text) != nil, Clauses.split(text).count == 1, !AppIndex.fold(text).contains("mouse") else { return nil }
        switch QuickCommand.parse(text, apps: apps) {
        case .openApp(let name, _): return TerraDecision(action: .open_app, value: name, target: "")
        case .volume(let level) where AppIndex.fold(text).contains(/\b(?:volume|som|sound)\b/): return TerraDecision(action: .set_volume, value: level, target: "")
        case .press(let label):
            // What sends, deletes or buys is weighed by the brain, with the whole sentence.
            guard !SafetyGate.isRisky(label: label), let control = await screen()?.exactly(label), !SafetyGate.isRisky(label: control.label) else { return nil }
            return TerraDecision(action: .click, value: label, target: "")
        default: return nil
        }
    }

    /// The correction to a numbered page control confirmed a moment ago. Only the explicit phrase counts. The window and address must still be
    /// the ones the move led to, the app in front must be the one the move was made in, and the sibling must be the one exact unique control
    /// that is not risky. The window is checked from the last reading before any new one is asked for, and again on the screen read for siblings.
    private static func numberedCorrection(_ text: String, screen: () async -> Screen?, now: Date) async -> TerraDecision? {
        guard let memory = confirmedNumbered, let number = NumberedNavigation.correctionNumber(text) else { return nil }
        guard now.timeIntervalSince(memory.at) <= NumberedNavigation.ttl else {
            confirmedNumbered = nil
            return nil
        }
        guard NumberedNavigation.sameWindow(memory, now: pageNow, frontPID: frontmostPID()) else { return nil }
        guard let seen = await screen() else { return nil }
        let privateOrChat = SafetyGate.isPrivate(app: seen.app, title: seen.title) || SystemTurn.isChatApp(seen.app) || seen.chatName != nil
        guard NumberedNavigation.sameDocument(memory, now: pageNow, frontPID: frontmostPID(), app: seen.app, title: seen.title,
                                              browser: SafetyGate.isBrowser(seen.app), privateOrChat: privateOrChat) else { return nil }
        let candidates = seen.controls.map {
            NumberedNavigation.Candidate(label: $0.label, role: $0.role, enabled: $0.isEnabled, isField: $0.isField, risky: SafetyGate.isRisky(label: $0.label))
        }
        guard let label = NumberedNavigation.sibling(of: memory, number: number, candidates: candidates, now: now) else { return nil }
        return TerraDecision(action: .click, value: label, target: "")
    }

    /// The window and not a tab, a file or the app. Shortcuts close other things in some apps, and its X never does.
    static func closesWindow(_ text: String) -> Bool {
        guard let said = order(in: text) else { return false }
        return matches(#"^(?:agora )?(?:fecha|feche|fechar|close) (?:a |essa |esta |the |this )?(?:janela|tela|window)(?: (?:aqui|ai|atual|da frente))?$"#, said)
    }

    /// True when "mais um pouco" would continue a recent scroll and only the window is left to check.
    /// Read the window, then call `resolve` with the updated target.
    func needsWindow(_ text: String, app: Toolbox.Target?, now: Date = Date()) -> Bool {
        guard app?.windowID == nil, let said = Self.order(in: text), Self.continuations.contains(said) else { return false }
        return recent(in: app, now: now) != nil
    }

    /// Call only after the executor confirmed the movement, with the target it ended on.
    /// Other apps do not confirm that they scrolled, so only browsers and WhatsApp can be continued.
    func record(_ decision: TerraDecision, app: Toolbox.Target?, now: Date = Date()) {
        last = nil
        guard decision.action == .scroll, ["up", "down"].contains(decision.value),
              let app, let windowID = app.windowID, app.isWhatsApp || SafetyGate.isBrowser(app.appName) else { return }
        last = Scroll(direction: decision.value, pid: app.pid, windowID: windowID, at: now)
    }

    /// "Nova conversa" and cancel both reach this through the Conductor's reset of the live context: a remembered move never outlives them.
    func reset() {
        last = nil
        Self.confirmedNumbered = nil
    }

    private static func frontmostPID() -> Int? { NSWorkspace.shared.frontmostApplication.map { Int($0.processIdentifier) } }

    private func recent(in app: Toolbox.Target?, now: Date) -> Scroll? {
        guard let last, last.pid == app?.pid, (0...Self.memory).contains(now.timeIntervalSince(last.at)) else { return nil }
        return last
    }

    // MARK: - Reading

    /// The order in its plain form. `normal` drops quotes and courtesies, so what they say about the request is checked before.
    static func order(in text: String) -> String? {
        guard !text.contains(where: { "?\"“”".contains($0) }), !Negation.refuses(text) else { return nil }
        // A recognizer often leaves the question mark out of "dá pra descer" and "can you scroll down".
        guard !matches(#"\b(?:da (?:pra|para)|voce pode|can you|could you)\b|\bne\W*$"#, AppIndex.fold(text)) else { return nil }
        let said = QuickCommand.normal(text)
        return said.isEmpty || said.count > 80 ? nil : said
    }

    private static let continuations: Set<String> = [
        "mais", "mais um pouco", "mais um pouquinho", "um pouco mais", "um pouquinho mais", "so mais um pouco", "so mais um pouquinho",
        "rola mais", "rola mais um pouco", "rola mais um pouquinho", "rola um pouco mais",
        "more", "a little more", "a bit more", "just a little more", "just a bit more", "scroll more", "scroll a little more", "scroll a bit more",
    ]

    private static let scrollVerbs: Set<String> = ["rola", "role", "rolar", "desce", "desca", "descer", "sobe", "suba", "subir", "vai", "va", "da", "faz", "scroll", "go"]
    private static let upWords: Set<String> = ["cima", "sobe", "suba", "subir", "topo", "comeco", "inicio", "up", "top"]
    private static let downWords: Set<String> = ["baixo", "embaixo", "desce", "desca", "descer", "fim", "final", "rodape", "down", "bottom"]

    static func isScroll(_ text: String) -> Bool { order(in: text).map { scroll($0) != nil || continuations.contains($0) } ?? false }

    /// `QuickCommand` takes "rola" alone as down. Here the direction has to be said, and only one of them.
    private static func scroll(_ said: String) -> TerraDecision? {
        let words = said.split(separator: " ").map(String.init)
        guard let verb = words.first, scrollVerbs.contains(verb),
              case .scroll(let direction, let amount)? = QuickCommand.parse(said, apps: { _ in nil }) else { return nil }
        let up = !upWords.isDisjoint(with: words), down = !downWords.isDisjoint(with: words)
        guard up != down, up == (direction == .up) else { return nil }
        return TerraDecision(action: .scroll, value: direction.rawValue, target: "\(amount)")
    }

    /// Left out on purpose: closing and reloading lose what was typed, "troca de aba" does not say which one,
    /// "volta" alone may mean the scroll, and "próxima página" is usually a link of the page itself.
    private static func browserKeys(_ said: String) -> String? {
        for (pattern, keys) in browserOrders where matches("^(?:\(pattern))$", said) { return keys }
        let words = said.split(separator: " ").map(String.init)
        if matches(#"^(?:go|switch) to (?:the )?(?:first|second|third|fourth|fifth|sixth|seventh|eighth|last) tab$"#, said),
           let place = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "last"].firstIndex(of: words[words.count - 2]) {
            return "cmd+\(place + 1)"
        }
        if matches(#"^(?:go|switch) to tab (?:number )?[1-8]$"#, said), let number = words.last { return "cmd+\(number)" }
        // "Vai pra aba 3", "abre a última aba".
        if case .keys(let keys)? = QuickCommand.parse(said, apps: { _ in nil }), matches(#"^cmd\+[1-9]$"#, keys) { return keys }
        return nil
    }

    private static let browserOrders: [(pattern: String, keys: String)] = [
        (#"(?:(?:vai|va|passa|passe|muda|mude|troca|troque) (?:para |pra )(?:a )?)?(?:proxima (?:aba|guia)|(?:aba|guia) seguinte)"#, "ctrl+tab"),
        (#"(?:(?:go|switch|move) to )?(?:the )?next tab"#, "ctrl+tab"),
        (#"(?:(?:vai|va|volta|volte|passa|passe|muda|mude|troca|troque) (?:para |pra )(?:a )?)?(?:aba|guia) anterior|(?:volta|volte) uma (?:aba|guia)"#, "ctrl+shift+tab"),
        (#"(?:(?:go|go back|switch|move) to )?(?:the )?previous tab"#, "ctrl+shift+tab"),
        (#"(?:(?:abre|abra|abrir|cria|crie) )?(?:uma )?(?:nova (?:aba|guia)|(?:aba|guia) nova)|(?:abre|abra|cria|crie) (?:uma|outra) (?:aba|guia)"#, "cmd+t"),
        (#"(?:open )?(?:a )?new tab"#, "cmd+t"),
        (#"(?:volta|volte|voltar) (?:uma pagina|a pagina|(?:(?:para |pra )(?:a )?|a )pagina anterior)|go back (?:a|one) page|go back to the previous page"#, "cmd+["),
        (#"(?:avanca|avance|avancar) uma pagina|go forward (?:a|one) page"#, "cmd+]"),
    ]

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
