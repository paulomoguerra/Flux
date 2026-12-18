import Foundation

/// What was tried on the Mac since the user last spoke, so a brain never does again something that may already have happened.
/// It lives in memory for one turn. What was typed is kept only to recognise a repeat and is never logged.
struct ActionLedger {
    enum Result: Equatable {
        /// The driver took it.
        case done
        /// The driver refused it, so nothing happened.
        case failed
        /// Flux stopped it before it reached the driver.
        case refused
        /// It reached the Mac, or part of it did, and nobody knows what came of it.
        case uncertain
        /// A scroll that moved nothing: the end of the page, or a page that does not scroll.
        case still
    }

    /// What the driver said about the calls one tool made.
    struct Delivery: Equatable {
        var tried = false
        var landed = false
        var lost = false
        var unverified = false

        mutating func note(_ reply: [String: Any]) {
            tried = true
            unverified = unverified || reply.mayHaveHappened
            if reply.deliveryLost || reply.failureText != nil && reply.mayHaveHappened {
                lost = true
            } else if reply.failureText == nil {
                landed = true
            }
        }
    }

    /// `record` is something made without a window: an event, a reminder, a note, a shortcut run.
    enum Kind: Equatable { case control, focus, typing, commit, scroll, opening, quitting, sound, record }

    struct Action: Hashable {
        var kind: Kind
        var app: String
        /// Names the control, keys or menu item, never its row number: rows are numbered again at every read.
        var target: String
        var typed: String?
        /// Scrolling, opening and the volume may be repeated freely.
        var guarded: Bool

        init(kind: Kind, app: String, target: String, typed: String? = nil, guarded: Bool = true) {
            self.kind = kind
            self.app = app
            self.target = target
            self.typed = typed
            self.guarded = guarded
        }

        /// Nil for tools that only read, and for `delegate`, whose own steps come through here.
        /// `weighty` is what the safety gate says about sending, deleting, paying and the like.
        init?(tool: String, args: [String: JSONValue], app: String, control: Toolbox.Row?, weighty: Bool) {
            func text(_ key: String) -> String { ActionLedger.plain(args[key]?.stringValue ?? "") }
            let named = control.map { [$0.role, ActionLedger.plain($0.label), $0.automationID].joined(separator: "|") } ?? ""
            let isField = control.map { TreeParser.fields.contains($0.role) } ?? false
            switch tool {
            case "press", "double_click":
                self.init(kind: weighty ? .commit : isField ? .focus : .control, app: app, target: "press \(named)")
            case "right_click":
                self.init(kind: .control, app: app, target: "right_click \(named)")
            case "type_text":
                self.init(kind: weighty ? .commit : .typing, app: app, target: "type \(named)", typed: text("text"))
            case "press_keys":
                let combo = SafetyGate.parseKeys(args["keys"]?.stringValue ?? "")
                let sends = combo.key == "return" || combo.modifiers.contains("ctrl") && ["m", "j"].contains(combo.key ?? "")
                let keys = (combo.modifiers.sorted() + [combo.key ?? ""]).joined(separator: "+")
                self.init(kind: weighty || sends ? .commit : .control, app: app, target: "keys \(keys)")
            // Moving the pointer does nothing, so it neither succeeds nor makes up for a failure.
            case "mouse" where text("action") == "move": return nil
            case "mouse": self.init(kind: weighty ? .commit : .control, app: app, target: "mouse \(text("action")) \(named) \(ActionLedger.plain(text("what"))) \(text("x")),\(text("y"))")
            case "context_menu": self.init(kind: weighty ? .commit : .control, app: app, target: "context \(text("row")) \(ActionLedger.plain(text("item")))")
            case "flux_window", "undo", "watch_window": self.init(kind: .control, app: "", target: tool, guarded: false)
            case "close_window": self.init(kind: .control, app: app, target: "close window")
            case "close_notification": self.init(kind: .control, app: "", target: "notification \(ActionLedger.plain(text("text")))", guarded: false)
            case "menu":
                let path = (args["path"]?.stringValue ?? "").split(separator: ">").map { ActionLedger.plain(String($0)) }
                self.init(kind: weighty ? .commit : .control, app: app, target: "menu \(path.joined(separator: ">"))")
            case "scroll": self.init(kind: .scroll, app: app, target: "scroll \(text("direction"))", guarded: false)
            case "open_app": self.init(kind: .opening, app: "", target: "app \(text("name"))", guarded: false)
            case "open_url": self.init(kind: .opening, app: "", target: "url \(text("url"))", guarded: false)
            case "quit_app": self.init(kind: .quitting, app: "", target: "quit \(text("name"))", guarded: false)
            case "calendar_add", "reminder_add", "reminder_done", "note_add", "run_shortcut", "mail_draft", "code_start", "code_send", "apple_change":
                self.init(kind: .record, app: "", target: ([tool] + args.keys.sorted().map { "\($0)=\(text($0))" }).joined(separator: " "))
            case "set_volume": self.init(kind: .sound, app: "", target: "volume", guarded: false)
            default: return nil
            }
        }
    }

    private struct Doubt { let action: Action; var seen = false; var goal: String? = nil }

    /// Changes with every request, so a late answer to a stopped turn is not written into the next one.
    private(set) var turn = 0
    private var doubts: [Doubt] = []
    private var failures: [(action: Action, count: Int)] = []
    private var scrolled: [Action] = []
    private var unmet: [Kind] = []
    /// Apps where a brain's text was not written. Sending there would send whatever the field already held.
    private var unwritten: Set<String> = []
    private(set) var acted = false
    /// Steps that changed nothing, counted in a row for each step. Two in a row for one step is a loop.
    private var stuck: [Action: Int] = [:]
    /// Other steps that got stuck while a loop was on. Two is the most a brain may try before it has to say what did not work.
    private var detours = 0
    /// The user switched to another app during this job. Actions wait until the window the job read is found again as it was.
    private var tookOver = false
    /// Sending or deleting is not left to a job the user took over: it waits for a new order.
    private var sendingHeld = false
    /// The last reading of the window (find, look) and how many times in a row it came back the same, with nothing done between.
    private var readRepeat: (fingerprint: Int, count: Int)?

    /// Said after the same reading came back three times with nothing done between it.
    static let sameReading = "That is the same reading as the last two times, and nothing was done in between. It has not changed: try another way, or tell the user."

    /// A new request from the user is a new order, even in the same words.
    mutating func reset() { self = ActionLedger(turn: turn + 1) }

    /// The user moved to another app during this job. Nothing else is done until the window is read again, and sending waits for a new order.
    mutating func noteTakeover() {
        tookOver = true
        sendingHeld = true
    }

    /// The window was read again after a takeover, so the next step can be chosen from what is there now.
    /// Called only when the window found is the one read before the switch; see `TargetGuard.clearsTakeover`.
    mutating func noteFreshRead() { tookOver = false }

    /// Whether a takeover is still in place. Ordered steps from the user's own words are not held by it.
    var isTakenOver: Bool { tookOver }

    /// Names the goal a doubt waits for, so a later proof of that same goal settles it. `saw(fields:)` does the same for typed text.
    mutating func tag(_ action: Action, goal: String) {
        for index in doubts.indices where doubts[index].action == action { doubts[index].goal = goal }
    }

    /// A proof of this goal was seen: doubts that waited for it are settled, as an earlier copy is once a later copy is seen to land.
    mutating func settle(goal: String) {
        for index in doubts.indices where doubts[index].goal == goal { doubts[index].seen = true }
    }

    /// Counts a reading of the window that came back with the same text as the one before, with nothing done between.
    mutating func noteRead(_ text: String) -> Int {
        let fingerprint = text.hashValue
        let count = readRepeat?.fingerprint == fingerprint ? (readRepeat?.count ?? 0) + 1 : 1
        readRepeat = (fingerprint, count)
        return count
    }

    init() {}
    private init(turn: Int) { self.turn = turn }

    /// Whether the model may be about to claim something nobody could confirm: an action with an unknown result, or a
    /// failure that no later success of the same kind made up for.
    /// A takeover that no fresh read has settled counts too: what was done before it may no longer be what is on the screen.
    var unconfirmed: Bool { !unmet.isEmpty || doubts.contains { !$0.seen } || tookOver }

    /// What is missing is only an event, a note or a thread that was turned down for a known reason, so nothing is in doubt.
    var onlyTurnedDown: Bool { unmet == [.record] && !doubts.contains { !$0.seen } }

    /// Why a brain may not take this step now, or nil.
    func refusal(of action: Action) -> String? {
        guard action.guarded else { return nil }
        if sendingHeld, action.kind == .commit {
            return "Blocked: the user took over the Mac during this job, so sending or deleting needs a new order from them. Tell them what is left."
        }
        if tookOver {
            return "Blocked: the user switched to another app during this job. Call find to read the window in front again, then do only what is still asked."
        }
        if doubts.contains(where: { Self.repeats(action, $0) }) {
            return "Blocked: this may already have happened and its result could not be confirmed. Do not repeat it or do it another way. Check with find or look, then tell the user what could not be confirmed."
        }
        if action.kind == .commit, unwritten.contains(action.app) {
            return "Blocked: the text was not written, so sending now could send something else. Call find, write it in the message field and only then send. If there is no field, tell the user."
        }
        // A loop: a step that changed nothing twice. A different step may be tried, twice at most, then the job stops.
        if stuck.contains(where: { $0.value >= 2 }) {
            if stuck[action, default: 0] >= 2 {
                return detours >= 2
                    ? "Blocked: three different ways were tried and none changed the screen. Stop, and tell the user what did not work."
                    : "Blocked: this step changed nothing twice in a row, so it is a loop. Try one different safe way: find the control again, press another control, or use a keyboard shortcut. Do not repeat it."
            }
            if detours >= 2 {
                return "Blocked: three different ways were tried and none changed the screen. Stop, and tell the user what did not work."
            }
        }
        if failures.contains(where: { $0.action == action && $0.count >= 2 }) {
            return "Blocked: this failed twice in a row and would fail again. Try a different way, or tell the user it did not work."
        }
        return nil
    }

    /// `ordered` steps come from Flux's own checked flows. Their failures are handled there; only their doubts matter to a brain.
    mutating func record(_ action: Action, _ result: Result, ordered: Bool = false) {
        readRepeat = nil
        switch result {
        case .done:
            acted = true
            stuck = [:]
            detours = 0
            doubts.removeAll { $0.action == action }
            if action.typed != nil { unwritten.remove(action.app) }
            if action.kind == .scroll {
                if !scrolled.contains(action) { scrolled.append(action) }
            } else {
                // Something changed, so what was refused before may work now.
                failures = []
            }
            unmet.removeAll { $0 == action.kind || $0 == .focus && action.kind == .typing }
        case .still:
            // Reaching the end after having moved is what "rola até o fim" asks for.
            record(action, scrolled.contains(action) ? .done : .refused, ordered: ordered)
        case .uncertain:
            noteStuck(action)
            if !doubts.contains(where: { $0.action == action }) { doubts.append(Doubt(action: action)) }
            if action.typed != nil { unwritten.remove(action.app) }
        case .failed, .refused:
            // Only a step the driver actually answered counts toward a loop. A refusal came before the driver, for example a stale row:
            // that is answered by reading the window again, not by trying another way.
            if result == .failed { noteStuck(action) }
            if result == .failed {
                if let index = failures.firstIndex(where: { $0.action == action }) { failures[index].count += 1 }
                else { failures.append((action, 1)) }
            }
            if !ordered, !unmet.contains(action.kind) { unmet.append(action.kind) }
            if !ordered, action.typed?.isEmpty == false { unwritten.insert(action.app) }
        }
    }

    /// A step that changed nothing. Trying a different step while one is stuck counts as a detour.
    private mutating func noteStuck(_ action: Action) {
        if stuck[action] == nil, stuck.contains(where: { $0.value >= 2 }) { detours += 1 }
        stuck[action, default: 0] += 1
    }

    /// A field that now holds exactly the uncertain text settles that doubt. The text is there, so typing it again stays blocked.
    mutating func saw(fields: [String], app: String) {
        guard !doubts.isEmpty else { return }
        let shown = fields.map(Self.plain)
        for index in doubts.indices where doubts[index].action.app == app {
            if let typed = doubts[index].action.typed, !typed.isEmpty, shown.contains(typed) { doubts[index].seen = true }
        }
    }

    private static func repeats(_ action: Action, _ doubt: Doubt) -> Bool {
        let before = doubt.action
        guard action.app == before.app else { return false }
        if action.target == before.target, action.typed == before.typed { return true }
        // The same note in other words would still be there twice.
        if action.kind == .record, before.kind == .record { return action.target.split(separator: " ").first == before.target.split(separator: " ").first }
        // The same text in another field, or the rest of a text that landed in part, could leave it there twice.
        if let new = action.typed, let old = before.typed, !new.isEmpty, !old.isEmpty, new.contains(old) || old.contains(new) { return true }
        guard action.kind == .commit, !doubt.seen else { return false }
        // Return after an unanswered press of Send is the same message twice, and after an unanswered typing it sends half of one.
        return before.kind == .commit || before.typed != nil
    }

    /// Judged from what the driver answered. The wording alone cannot tell a refusal from an answer that was lost.
    static func judge(_ outcome: ToolOutcome, _ delivery: Delivery, action: Action? = nil) -> Result {
        let result = judgedByDelivery(outcome, delivery, action: action)
        // A check made after the act may lower a success. It never turns a doubt or a failure into a success.
        guard result == .done, let check = outcome.check else { return result }
        return check
    }

    private static func judgedByDelivery(_ outcome: ToolOutcome, _ delivery: Delivery, action: Action? = nil) -> Result {
        if delivery.unverified, let action, action.kind == .commit || action.kind == .typing { return .uncertain }
        if let chat = outcome.chatScroll {
            return switch chat {
            case .moved, .latest: .done
            case .unchanged: .still
            case .missing, .wrongChat: .refused
            default: .uncertain
            }
        }
        if let page = outcome.pageScroll {
            return switch page {
            case .moved, .unseen: .done
            case .stationary: .still
            case .unavailable: .refused
            case .refused: .failed
            case .changed, .uncertain: .uncertain
            }
        }
        if let view = outcome.viewScroll {
            return switch view {
            case .moved, .unseen: .done
            case .stationary: .still
            case .uncertain: .uncertain
            }
        }
        if delivery.lost { return .uncertain }
        guard outcome.declined || outcome.text == "Stopped by the user." || Toolbox.isFailure(outcome.text) else { return .done }
        // An earlier piece of the text went in before this one failed.
        if delivery.landed { return .uncertain }
        return delivery.tried ? .failed : .refused
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
