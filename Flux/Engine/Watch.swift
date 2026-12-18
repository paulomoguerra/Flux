import AppKit

/// "Me avisa quando terminar", "quando aparecer 'Aprovado', clica em Publicar": what to wait for in the window in front, and what to do then.
struct WatchRequest: Equatable {
    enum Condition: Equatable {
        /// Something under way comes to an end: a build, a download, an answer being written, a page loading.
        case finished
        case appears(String)
        case changed
        /// Someone writes in the conversation that is open.
        case answered
    }

    var condition: Condition
    /// The order to carry out once it happens, in the user's words.
    var followUp: String?
    /// Nothing says what is to finish, so while Flux is working it means Flux's own job.
    var isBare = false
    /// Only an error is waited for: a new line that says "erro", "error", "falhou" or "failed" ends the watch, whatever `condition` says.
    var failing = false

    enum Order: Equatable { case start(WatchRequest), stop, list }

    static func order(in text: String) -> Order? {
        let said = QuickCommand.normal(QuickCommand.withoutLeadIn(text))
        if matches(said, #"^(?:para|pare|parar|pode parar|cancela|cancele|esquece|tira|desliga) (?:de |o |os |esse |com o |com os )?(?:vigiar|vigia|aviso|avisos|avisar|monitorar|ficar de olho|olhar a tela)\b"#)
            || matches(said, #"^nao precisa (?:mais )?(?:me )?(?:avisar|vigiar|ficar de olho)\b"#)
            || matches(said, #"^(?:stop|cancel) (?:the )?(?:watching|watch|watches|alert|alerts)\b"#) { return .stop }
        if matches(said, #"^(?:o )?que (?:e que )?(?:voce|tu|vc) (?:esta|ta) (?:vigiando|esperando|monitorando)\b|^what are you (?:watching|waiting for)\b"#) { return .list }
        // A download, an app that closes or an app coming back is an automation's (FluxAutomations answers it), not a window's.
        if AutomationNatural.owns(text) { return nil }
        return read(text).map(Order.start)
    }

    static func read(_ text: String) -> WatchRequest? {
        let said = QuickCommand.withoutLeadIn(text).trimmingCharacters(in: CharacterSet(charactersIn: " .!?…"))
        let tell = #"(?:(?:voce|você|vc) )?(?:(?:pode|poderia|consegue) )?(?:me )?(?:avisa|avise|avisar|chama|chame|chamar|fala|fale|diz|diga|notifica|notifique)(?: pra mim| a mim| me)?"#
        let when = #"(?:quando|assim que|logo que|na hora que)"#
        // "Me avisa quando terminar", "fica de olho nisso e me avisa quando terminar".
        if let found = cut(said, #"^(?:(?:fica|fique) de olho(?: n\w+)?(?: [\wÀ-ÿ ]{1,40}?)?(?:,| e) )?"# + tell + " " + when + " (.+)$")
            ?? cut(said, #"^(?:(?:please|can you|could you) )?(?:(?:tell|alert|notify|ping|warn) me|let me know) (?:when|once|as soon as) (.+)$"#) {
            return split(found[0], tells: true)
        }
        // "Quando terminar, me avisa", "assim que carregar, clica em Entrar".
        if let found = cut(said, "^" + when + " (.+)$") ?? cut(said, #"^(?:when|once|as soon as) (.+)$"#) { return split(found[0], tells: false) }
        // "Espera carregar e clica em Entrar".
        if let found = cut(said, #"^(?:espera|espere|aguarda|aguarde|wait (?:for it to|until it|until)) (.+)$"#) { return split(found[0], tells: false) }
        return nil
    }

    /// Separates what to wait for from what to do then. Without `tells`, only a sentence that says what to do is a request to wait:
    /// "quando terminar a reunião eu volto" is talk.
    private static func split(_ text: String, tells: Bool) -> WatchRequest? {
        var waited = text, order: String?
        for piece in pieces(of: text) where order == nil {
            let then = piece.then.replacingOccurrences(of: #"^(?:aí|ai|então|entao|depois|then)[, ]+"#, with: "", options: [.regularExpression, .caseInsensitive])
            let said = QuickCommand.normal(then)
            guard !said.isEmpty else { continue }
            if matches(said, #"^(?:(?:voce|vc) )?me (?:avisa|avise|chama|chame|fala|diz|notifica)$|^(?:tell me|let me know|alert me|notify me|ping me)$"#) {
                (waited, order) = (piece.waited, "")
            } else if Agent.isOrderVerb(said.split(separator: " ").first.map(String.init) ?? "") {
                (waited, order) = (piece.waited, then)
            }
        }
        guard tells || order != nil, let condition = condition(in: waited) else { return nil }
        let bare = condition == .finished && QuickCommand.normal(waited).split(separator: " ").count <= 2
        return WatchRequest(condition: condition, followUp: order.flatMap { $0.isEmpty ? nil : $0 }, isBare: bare)
    }

    /// Every place where the sentence could turn from waiting to doing, the first one first.
    private static func pieces(of text: String) -> [(waited: String, then: String)] {
        guard let regex = try? NSRegularExpression(pattern: #",\s*(?:e\s+|and\s+)?|\s+(?:e|and)\s+"#, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            return (String(text[..<range.lowerBound]), String(text[range.upperBound...]))
        }
    }

    private static func condition(in text: String) -> Condition? {
        let said = QuickCommand.normal(text)
        // "Quando não aparecer mais" and the like are not read; another brain may make sense of them.
        guard !said.isEmpty, !matches(said, #"\b(?:nao|not|eu|i)\b"#) else { return nil }
        if matches(said, #"\b(?:responder|responderem|respondido|chegar (?:uma |alguma |a )?(?:nova )?(?:mensagem|resposta)|replies|reply|answers|(?:new )?message (?:arrives|comes))\b"#) { return .answered }
        // The end of something is asked for far more often than a word, so it goes first: "aparecer pronto" still names a word.
        if let found = cut(text, #"^(?:aparecer|surgir|mostrar|estiver escrito|chegar (?:em|a|no|na)|der)\s+(?:escrito\s+|a palavra\s+|o texto\s+|a mensagem\s+)?(.+)$"#)
            ?? cut(text, #"^(.+?)\s+(?:aparecer|surgir|appears|shows up)(?:\s+(?:na tela|aí|ai|on (?:the )?screen))?$"#)
            ?? cut(text, #"^(?:you see|it says|it shows|it reaches)\s+(.+)$"#) {
            let word = found[0].trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”‘’«»"))
            let vague: Set<String> = ["alguma coisa", "algo", "algo novo", "novidade", "something", "anything"]
            if vague.contains(QuickCommand.normal(word)) { return .changed }
            return word.isEmpty || word.count > 80 ? nil : .appears(word)
        }
        if matches(said, #"\b(?:terminar|terminarem|acabar|acabarem|concluir|concluido|finalizar|completar|carregar|parar|ficar pronto|ficar pronta|estiver pronto|estiver pronta|finishes|finished|is done|is ready|completes|loads|ends|stops|finish|load|is complete)\b"#) { return .finished }
        if matches(said, #"\b(?:mudar|mudarem|atualizar|alterar|changes|updates|change)\b"#) { return .changed }
        return nil
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    private static func cut(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}

/// What a window says at one moment. Lives in memory for as long as it is watched.
struct WindowText: Equatable {
    var lines: [String]
    /// The lines outside of fields. What is written in a field is the user's own, not something that happened.
    var shown: [String]
    /// The window shows something under way: a progress bar, a spinner, or a button to stop it.
    var isBusy = false

    private static let stops: Set<String> = ["stop", "parar", "interromper", "stop generating", "parar de gerar", "stop response", "parar resposta", "interrupt"]

    init(lines: [String], fields: [String] = [], isBusy: Bool = false) {
        (self.lines, self.shown, self.isBusy) = (lines + fields, lines, isBusy)
    }

    /// A terminal is one big text area, and there what it shows is the point.
    init(elements: [[String: Any]], terminal: Bool) {
        (lines, shown) = ([], [])
        for element in elements {
            let role = element["role"] as? String ?? ""
            if ["AXMenuBar", "AXMenuBarItem", "AXMenuItem", "AXMenu", "AXScrollBar", "AXValueIndicator"].contains(role) { continue }
            let said = ["title", "label", "value", "description"].compactMap { element[$0] as? String }.map(TreeParser.visible).filter { !$0.isEmpty }
            if role == "AXProgressIndicator" || role == "AXBusyIndicator" { isBusy = true }
            if role == "AXButton", element["enabled"] as? Bool != false, said.contains(where: { Self.stops.contains(QuickCommand.normal($0)) }) { isBusy = true }
            // A terminal is one long text area, so its text counts line by line.
            let parts = Set(said.flatMap { $0.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty })
            lines += parts.sorted()
            let isField = TreeParser.fields.contains(String(role.dropFirst(2))) && !(terminal && role == "AXTextArea")
            if !isField { shown += parts.sorted() }
        }
    }

    func count(of words: String) -> Int {
        let wanted = AppIndex.fold(words)
        return shown.filter { AppIndex.fold($0).contains(wanted) }.count
    }
}

/// Decides, reading after reading, whether what was asked for has happened. It only ever tells what it saw.
struct WatchJudge {
    enum Seen: Equatable {
        case noLongerBusy
        /// It had been changing and then stayed the same for this many seconds.
        case wentQuiet(Int)
        case line(String)
    }

    /// How long a window that was changing has to stay the same to count as finished.
    static let quiet: TimeInterval = 12
    let condition: WatchRequest.Condition
    /// Only a new error line counts, so the condition is not read.
    let failing: Bool
    private let first: WindowText
    private var last: WindowText
    private var changedAt: Date?
    private var wasBusy: Bool
    private var idleReads = 0
    private var candidate: String?

    init(_ condition: WatchRequest.Condition, first: WindowText, failing: Bool = false) {
        self.condition = condition
        self.failing = failing
        self.first = first
        last = first
        wasBusy = first.isBusy
    }

    /// True when the word asked for is on the window from the start, so there is nothing to wait for.
    var alreadyThere: Bool { if !failing, case .appears(let word) = condition { first.count(of: word) > 0 } else { false } }
    var startsBusy: Bool { first.isBusy }

    /// Words that say something went wrong, as the window shows them.
    static func isFailure(_ line: String) -> Bool {
        QuickCommand.normal(line).range(of: #"\b(?:erro|error|falhou|falhar|failed|failure|falha|exception)\b"#, options: .regularExpression) != nil
    }

    mutating func feed(_ now: WindowText, at date: Date) -> Seen? {
        defer { last = now }
        let changed = now.lines != last.lines
        if changed { changedAt = date }
        if failing {
            return news(in: now, since: first).first(where: Self.isFailure).map { .line($0) }
        }
        switch condition {
        case .appears(let word):
            return now.count(of: word) > first.count(of: word) ? .line(word) : nil
        case .changed:
            return news(in: now, since: first).first.map { .line($0) } ?? (now.shown != first.shown ? .line("") : nil)
        case .answered:
            // Seen twice, because a name with "digitando…" comes and goes.
            let line = news(in: now, since: first).last { !Self.isChatNoise($0) }
            defer { candidate = line }
            return line != nil && line == candidate ? .line(line!) : nil
        case .finished:
            if now.isBusy {
                wasBusy = true
                idleReads = 0
                return nil
            }
            if wasBusy {
                idleReads += 1
                // A spinner may leave for an instant between two steps.
                return idleReads >= 3 ? .noLongerBusy : nil
            }
            guard let changedAt else { return nil }
            let still = date.timeIntervalSince(changedAt)
            return still >= Self.quiet ? .wentQuiet(Int(still)) : nil
        }
    }

    private func news(in now: WindowText, since before: WindowText) -> [String] {
        let old = Set(before.shown)
        return now.shown.filter { !old.contains($0) }
    }

    private static func isChatNoise(_ line: String) -> Bool {
        let said = QuickCommand.normal(line)
        return said.range(of: #"^(?:sua mensagem|your message|voce:|you:)|\b(?:digitando|gravando|typing|recording|online|visto por ultimo|last seen|lida|entregue|read|delivered)\b|^\d{1,2}:\d{2}$"#, options: .regularExpression) != nil
    }
}

/// Reads windows in the background until what was asked for happens. It has its own connection to the driver, so its reads can neither
/// renumber the rows a running turn works with nor hold that turn's connection.
@MainActor
final class Watcher {
    struct Window: Equatable {
        let pid: Int
        let id: Int
        let app: String
        let title: String
    }

    /// `lost` is a window that is still there and can no longer be read.
    enum Ending: Equatable { case seen(WatchJudge.Seen), closed, lost, expired }

    private struct Watch {
        let id: Int
        let window: Window
        let request: WatchRequest
        let task: Task<Void, Never>
    }

    static let most = 3
    static let longest: TimeInterval = 2 * 3600
    private static let names = SessionName("fluxwatch")
    private let connection = CuaConnection(names: Watcher.names, showsCursor: false)
    private var watches: [Watch] = []
    private var serial = 0
    private var closing: Task<Void, Never>?

    var onEnd: (Window, WatchRequest, Ending) -> Void = { _, _, _ in }
    var isWatching: Bool { !watches.isEmpty }
    var windows: [(window: Window, request: WatchRequest)] { watches.map { ($0.window, $0.request) } }

    enum Start: Equatable { case watching(busy: Bool), alreadyThere, unreadable, tooMany }

    func start(_ request: WatchRequest, on window: Window) async -> Start {
        guard watches.count < Self.most else { return .tooMany }
        closing?.cancel()
        guard case .text(let first) = await read(window), !first.lines.isEmpty, !Task.isCancelled else {
            closeIfIdle()
            return .unreadable
        }
        let judge = WatchJudge(request.condition, first: first, failing: request.failing)
        if judge.alreadyThere {
            closeIfIdle()
            return .alreadyThere
        }
        serial += 1
        let id = serial
        let task = Task { [weak self] in
            guard let ending = await self?.follow(window, judge), !Task.isCancelled else { return }
            self?.finish(id, ending)
        }
        watches.append(Watch(id: id, window: window, request: request, task: task))
        return .watching(busy: judge.startsBusy)
    }

    func stop() {
        watches.forEach { $0.task.cancel() }
        watches = []
        closeIfIdle()
    }

    private func finish(_ id: Int, _ ending: Ending) {
        guard let index = watches.firstIndex(where: { $0.id == id }) else { return }
        let watch = watches.remove(at: index)
        closeIfIdle()
        onEnd(watch.window, watch.request, ending)
    }

    private func follow(_ window: Window, _ start: WatchJudge) async -> Ending? {
        var judge = start
        let began = Date()
        var misses = 0
        while Date().timeIntervalSince(began) < Self.longest {
            // The first minutes are when most things end; after that the window is read less often.
            do { try await Task.sleep(for: .seconds(Date().timeIntervalSince(began) < 600 ? 2 : 5)) } catch { return nil }
            let reading = await read(window)
            if Task.isCancelled { return nil }
            switch reading {
            case .text(let now):
                misses = 0
                if let seen = judge.feed(now, at: Date()) { return .seen(seen) }
            case .partial: misses = 0
            case .none:
                misses += 1
                // An app that hangs for a while during a build is not a window that closed.
                if misses >= 2, await isOpen(window) == false { return .closed }
                if misses >= 30 { return .lost }
            }
        }
        return .expired
    }

    private enum Reading {
        case text(WindowText)
        /// The driver ran out of time. What is missing would look like a change, so the reading is not used.
        case partial
        case none
    }

    private func read(_ window: Window) async -> Reading {
        guard let binary = Paths.resolve("cua-driver") else { return .none }
        let reply = await connection.call("get_window_state", [
            "pid": window.pid, "window_id": window.id, "include_screenshot": false, "tree_format": "elements",
            "max_elements": 1500, "timeout_ms": 3000, "session": Self.names.current,
        ], binary: binary, timeout: 8)
        guard let reply, reply.failureText == nil, let elements = reply["elements"] as? [[String: Any]] else { return .none }
        if let reason = reply["truncation_reason"] as? String, !reason.contains("max_elements") { return .partial }
        // Plain text comes apart from the controls.
        return .text(WindowText(elements: elements + (reply["observations"] as? [[String: Any]] ?? []), terminal: SafetyGate.isTerminal(window.app)))
    }

    private func isOpen(_ window: Window) async -> Bool? {
        guard let app = NSRunningApplication(processIdentifier: pid_t(window.pid)), !app.isTerminated else { return false }
        guard let binary = Paths.resolve("cua-driver"),
              let reply = await connection.call("list_windows", ["pid": window.pid, "session": Self.names.current], binary: binary, timeout: 6),
              reply.failureText == nil, let windows = reply["windows"] as? [[String: Any]] else { return nil }
        return windows.contains { ($0["window_id"] as? NSNumber)?.intValue == window.id }
    }

    /// The second driver process lives only while something is watched.
    private func closeIfIdle() {
        guard watches.isEmpty else { return }
        closing?.cancel()
        closing = Task { [connection] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            await connection.close()
        }
    }
}
