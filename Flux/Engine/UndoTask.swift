import AppKit

/// What the last task changed, kept only in memory, so "desfaz tudo" can put back what can be put back and name what cannot.
struct UndoLog {
    enum Change: Equatable {
        /// `before` is nil when nobody read the field first.
        case text(window: Watcher.Window, field: Toolbox.Row?, typed: String, before: String?, replaced: Bool)
        case opened(pid: Int, name: String)
        case cameFrom(pid: Int, name: String)
        case page(URL, browser: String)
        /// Both how it was and how Flux left it: changed by anyone since, it is not Flux's to put back.
        case volume(before: Toolbox.Sound, after: Toolbox.Sound)
        case system(what: String, before: String, after: String)
        case quit(bundleID: String, name: String)
        case event(Agenda.Mark)
        case reminder(Agenda.Mark)
        case ticked(id: String, title: String)
        case note(Agenda.Mark)
        /// A click, a key or a menu item: what it did is for the app to know.
        case pressed(String)
        /// Sending, deleting, paying: there is no way back.
        case final(String, pid: Int)
    }

    struct Entry: Equatable {
        var request: String
        var changes: [Change] = []
        var turn = 0
        var at = Date.distantPast
    }

    private(set) var current = Entry(request: "")
    private(set) var last: Entry?

    /// A request that changed nothing, such as a question, leaves the task before it to be undone.
    mutating func begin(_ request: String) {
        keep()
        current = Entry(request: request, turn: current.turn + 1)
    }

    var turn: Int { current.turn }

    /// Something that finished after its turn was stopped still belongs to that turn.
    mutating func record(_ change: Change, turn: Int) {
        if turn == current.turn { record(change) }
        else if last?.turn == turn { last?.changes.append(change) }
        else if turn < current.turn, last.map({ $0.turn < turn }) ?? true { last = Entry(request: "", changes: [change], turn: turn, at: Date()) }
    }

    mutating func record(_ change: Change) {
        current.at = Date()
        // Only the first app the task came from counts, and a setting changed twice goes back to how it was before the first time.
        for (index, old) in current.changes.enumerated() {
            switch (old, change) {
            case (.cameFrom, .cameFrom): return
            case (.volume(let before, _), .volume(_, let after)): current.changes[index] = .volume(before: before, after: after); return
            case (.system(let a, let before, _), .system(let b, _, let after)) where a == b:
                current.changes[index] = .system(what: a, before: before, after: after)
                return
            default: continue
            }
        }
        current.changes.append(change)
    }

    /// The task to undo. `stopped` means the one that was still running: when it changed nothing yet, the one before it is left alone.
    mutating func take(stopped: Bool = false) -> Entry? {
        let turn = current.turn
        keep()
        // The request to undo has a turn of its own by now.
        guard !stopped || last?.turn == turn - 1 else { return nil }
        defer { last = nil }
        return last
    }

    /// What an undo that was itself stopped did not get to.
    mutating func giveBack(_ entry: Entry) { last = entry }

    private mutating func keep() {
        if current.changes.contains(where: { if case .cameFrom = $0 { false } else { true } }) { last = current }
        current.changes = []
    }

    /// "Desfaz tudo", "desfaz o que você fez". A bare "desfaz" stays what it is in every app: one step back.
    static func isAsked(_ text: String) -> Bool {
        let said = QuickCommand.normal(QuickCommand.withoutLeadIn(text))
        return [
            #"^(?:desfaz|desfaca|desfazer|reverte|reverta) (?:tudo(?: isso)?(?: (?:o )?que (?:voce|vc|tu) (?:fez|fizeste|acabou de fazer))?|(?:isso )?(?:o )?que (?:voce|vc|tu) (?:fez|fizeste|acabou de fazer)|(?:a |essa |esta |toda a )(?:ultima )?tarefa(?: toda| inteira)?|o ultimo pedido)$"#,
            #"^(?:volta|volte|deixa|deixe|coloca) tudo como (?:estava|era)(?: antes)?$"#,
            #"^(?:undo|revert) (?:all(?: of)?(?: that| this| it)?|everything(?: you did)?|what you (?:just )?did|(?:the |that |this )(?:last |whole )?task)$"#,
            #"^put everything back(?: (?:how|the way) it was)?$"#,
        ].contains { said.range(of: $0, options: .regularExpression) != nil }
    }

    /// What the field should hold once the typed text is gone, or nil when it can no longer be told apart from the rest.
    static func rest(of value: String, typed: String, before: String?, replaced: Bool) -> String? {
        func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let typed = plain(typed)
        if replaced { return plain(value) == typed ? before : nil }
        guard !typed.isEmpty else { return nil }
        let found = value.ranges(of: typed)
        guard found.count == 1 else { return nil }
        let left = value.replacingCharacters(in: found[0], with: "")
        if let before, plain(left) == plain(before) { return before }
        return left
    }

    struct Report: Equatable {
        var undone: [String] = []
        /// Could have been undone, and why it was not.
        var kept: [String] = []
        var pressed: [String] = []
        var final: [String] = []

        func text(pt: Bool) -> String {
            func list(_ items: [String]) -> String {
                items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + (pt ? " e " : " and ") + items.last!
            }
            var parts = [undone.isEmpty ? (pt ? "Não consegui desfazer nada dessa tarefa." : "I could not undo anything from that task.")
                         : (pt ? "Desfiz: " : "Undone: ") + list(undone) + "."]
            if !kept.isEmpty { parts.append((pt ? "Ficou como está: " : "Left as it is: ") + list(kept) + ".") }
            if !final.isEmpty { parts.append((pt ? "Isto não tem volta: " : "There is no way back from: ") + list(final) + ".") }
            if !pressed.isEmpty {
                let names = Array(pressed.prefix(3)) + (pressed.count > 3 ? [pt ? "mais \(pressed.count - 3)" : "\(pressed.count - 3) more"] : [])
                parts.append((pt ? "Isto eu não sei desfazer: " : "I can't undo: ") + list(names) + ".")
            }
            return parts.joined(separator: " ")
        }
    }
}

extension Toolbox {
    /// Puts back, from the last change to the first, whatever still stands as Flux left it. Nothing is claimed without looking again.
    func undoLastTask(stopped: Bool, pt: Bool) async -> String {
        _ = try? await finishing?.value
        guard let entry = undo.take(stopped: stopped) else {
            if stopped { return pt ? "Parei a tarefa. Ela ainda não tinha mudado nada." : "I stopped the task. It had not changed anything yet." }
            return pt ? "Não tenho nenhuma tarefa para desfazer." : "There is no task to undo."
        }
        isUndoing = true
        defer { isUndoing = false }
        var report = UndoLog.Report()
        var keptIn: Set<Int> = []
        func took(_ gone: Bool, _ name: String) {
            if gone { report.undone.append((pt ? "apaguei " : "deleted ") + name) }
            else { report.kept.append(name + (pt ? " (mudou ou não está mais lá)" : " (it changed or is gone)")) }
        }
        let sentFrom = Set(entry.changes.compactMap { if case .final(_, let pid) = $0 { pid } else { nil } })
        for (index, change) in entry.changes.enumerated().reversed() {
            if Task.isCancelled {
                undo.giveBack(.init(request: entry.request, changes: Array(entry.changes[...index]), turn: entry.turn, at: entry.at))
                break
            }
            switch change {
            case .pressed(let what):
                if !report.pressed.contains(what) { report.pressed.insert(what, at: 0) }
            case .final(let what, _):
                if !report.final.contains(what) { report.final.insert(what, at: 0) }
            case .text(let window, let field, let typed, let before, let replaced):
                let place = pt ? "o texto no \(window.app)" : "the text in \(window.app)"
                if let problem = await removeText(typed, from: field, in: window, before: before, replaced: replaced, pt: pt) {
                    // What was sent from that app left its field, and the button that sent it is already in the answer.
                    if sentFrom.contains(window.pid) { continue }
                    keptIn.insert(window.pid)
                    report.kept.append("\(place) (\(problem))")
                } else { report.undone.append(pt ? "tirei \(place)" : "removed \(place)") }
            case .opened(let pid, let name):
                guard let app = NSRunningApplication(processIdentifier: pid_t(pid)), !app.isTerminated else { continue }
                // Someone may have worked in it since, and not every app asks before closing.
                guard !keptIn.contains(pid), Date().timeIntervalSince(entry.at) < 120 else {
                    report.kept.append(pt ? "o \(name) aberto, porque você pode ter usado" : "\(name) open, since you may have used it")
                    continue
                }
                app.terminate()
                for _ in 0..<30 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
                if app.isTerminated { report.undone.append(pt ? "fechei o \(name)" : "closed \(name)") }
                else { report.kept.append(pt ? "o \(name) (ele ainda não fechou, talvez esteja perguntando se salva)" : "\(name) (it has not quit, it may be asking to save)") }
            case .page(let url, let browser):
                let host = url.host ?? url.absoluteString
                if await closePage(url, browser: browser) { report.undone.append(pt ? "fechei a página \(host)" : "closed \(host)") }
                else { report.kept.append(pt ? "a página \(host) (não é a que está na frente no navegador)" : "the page \(host) (it is not the one in front)") }
            case .volume(let before, let after):
                switch await restoreVolume(before, from: after) {
                case true?: report.undone.append(pt ? "voltei o volume para \(before.level)" : "put the volume back to \(before.level)")
                case nil: report.kept.append(pt ? "o volume (mudou depois)" : "the volume (it changed since)")
                case false?: report.kept.append(pt ? "o volume" : "the volume")
                }
            case .system(let what, let before, let after):
                let name = Self.systemName(what, pt)
                guard await SystemControl.current(what) == after else {
                    report.kept.append(name + (pt ? " (mudou depois)" : " (it changed since)"))
                    continue
                }
                let problem = await SystemControl.run(what, before)
                try? await Task.sleep(for: .milliseconds(300))
                if problem == nil, await SystemControl.current(what) == before { report.undone.append(pt ? "voltei \(name)" : "put \(name) back") }
                else { report.kept.append(name) }
            case .quit(let bundleID, let name):
                // It may have stayed open, asking whether to save.
                guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { continue }
                if Self.isFailure(await open(bundleID: bundleID, named: name).text) { report.kept.append(name) }
                else { report.undone.append(pt ? "abri o \(name) de novo" : "opened \(name) again") }
            case .event(let mark):
                took(Agenda.shared.remove(event: mark), pt ? "o evento “\(mark.title)”" : "the event “\(mark.title)”")
            case .reminder(let mark):
                took(Agenda.shared.remove(reminder: mark), pt ? "o lembrete “\(mark.title)”" : "the reminder “\(mark.title)”")
            case .note(let mark):
                took(await Notes.remove(mark), pt ? "a nota “\(mark.title)”" : "the note “\(mark.title)”")
            case .ticked(let id, let title):
                if (try? await Agenda.shared.tick(id, done: false)) != nil { report.undone.append(pt ? "reabri o lembrete “\(title)”" : "reopened the reminder “\(title)”") }
                else { report.kept.append(pt ? "o lembrete “\(title)”" : "the reminder “\(title)”") }
            case .cameFrom(let pid, let name):
                guard let app = NSRunningApplication(processIdentifier: pid_t(pid)), !app.isTerminated, !app.isActive else { continue }
                app.activate()
                report.undone.append(pt ? "voltei para o \(name)" : "went back to \(name)")
            }
        }
        return report.text(pt: pt)
    }

    /// Nil when the text is gone and the rest of the field is as it should be; otherwise why it stayed.
    private func removeText(_ typed: String, from field: Row?, in window: Watcher.Window, before: String?, replaced: Bool, pt: Bool) async -> String? {
        let gone = pt ? "a janela não está mais aberta" : "the window is no longer open"
        let changed = pt ? "ele mudou ou não está mais lá" : "it changed or is no longer there"
        guard let app = NSRunningApplication(processIdentifier: pid_t(window.pid)), !app.isTerminated else { return gone }
        aim(at: app)
        guard await bringForward(window) else { return gone }

        func find() async -> (control: Screen.Control, rest: String)? {
            guard let screen = await read(), target?.windowID == window.id else { return nil }
            let holding = screen.controls.filter { control in
                control.isField && control.role != "SecureTextField" && control.isEnabled
                    && (field == nil || field?.role == control.role && field?.label == control.label && field?.automationID == control.automationID)
            }.compactMap { control in UndoLog.rest(of: control.value, typed: typed, before: before, replaced: replaced).map { (control, $0) } }
            return holding.count == 1 ? holding[0] : nil
        }
        func holds(_ text: String, _ control: Screen.Control) async -> Bool {
            let now = await read()?.controls.first { $0.row == control.row && $0.role == control.role }
            return now.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) == text.trimmingCharacters(in: .whitespacesAndNewlines) } ?? false
        }
        guard let (control, rest) = await find() else { return changed }

        // Setting the whole value drops the formatting of a document, so a long text goes back the way a person would do it:
        // with ⌘Z, and only while nothing was written after Flux, because the steps to undo are shared with the user's own.
        // A text Flux put in place of another was already set whole.
        if control.role != "TextArea" || rest.isEmpty || replaced {
            _ = await execute("type_text", ["row": .number(Double(control.row)), "text": .string(rest), "replace": .bool(true)], ordered: true)
            for wait in [80, 250, 500] {
                try? await Task.sleep(for: .milliseconds(wait))
                if await holds(rest, control) { return nil }
            }
        }
        guard !replaced, rest == before, let still = await find(), still.rest == rest else { return changed }
        var value = still.control.value
        for _ in 0..<12 {
            guard !Task.isCancelled, !Self.isFailure(await execute("press_keys", ["keys": .string("cmd+z")], ordered: true).text) else { return changed }
            try? await Task.sleep(for: .milliseconds(150))
            guard let now = await read()?.controls.first(where: { $0.row == control.row && $0.role == control.role }) else { return changed }
            if now.value.trimmingCharacters(in: .whitespacesAndNewlines) == rest.trimmingCharacters(in: .whitespacesAndNewlines) { return nil }
            if now.value == value { return changed }
            // The app undid more than Flux wrote: give that back and stop.
            if now.value.count < rest.count {
                _ = await execute("press_keys", ["keys": .string("cmd+shift+z")], ordered: true)
                return changed
            }
            value = now.value
        }
        return changed
    }

    /// Closes the tab only while the page Flux opened is the one in front.
    private func closePage(_ url: URL, browser: String) async -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: browser).first else { return false }
        aim(at: app)
        guard let shown = await pageInFront(), Self.samePage(url, shown.address) else { return false }
        guard !Self.isFailure(await execute("press_keys", ["keys": .string("cmd+w")], ordered: true).text) else { return false }
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(150))
            aim(at: app)
            // A page that cannot be read is not a closed one; a window that left is.
            if await isOpen(.init(pid: Int(app.processIdentifier), id: shown.window, app: "", title: "")) == false { return true }
            if let now = await pageInFront(), now.window == shown.window, now.address != shown.address { return true }
        }
        return false
    }

    /// The same page and not merely the same site, whatever the browser added to the address.
    static func samePage(_ asked: URL, _ shown: URL) -> Bool {
        func site(_ url: URL) -> String { (url.host ?? "").lowercased().replacingOccurrences(of: #"^(?:www|m)\."#, with: "", options: .regularExpression) }
        func path(_ url: URL) -> String { url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        func query(_ url: URL) -> [URLQueryItem] { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        let there = query(shown)
        return !site(asked).isEmpty && site(asked) == site(shown) && path(asked) == path(shown) && query(asked).allSatisfy(there.contains)
    }

    private static func systemName(_ what: String, _ pt: Bool) -> String {
        let names = ["brightness": ("o brilho", "the brightness"), "dark_mode": ("a aparência", "the appearance"),
                     "wifi": ("o Wi-Fi", "Wi-Fi"), "bluetooth": ("o Bluetooth", "Bluetooth")]
        return names[what].map { pt ? $0.0 : $0.1 } ?? what
    }
}
