import Foundation

/// The decisions behind the evidence Flux asks for before it says an action reached the Mac. Pure: each rule takes what was seen,
/// so it can be tested without the Mac. The Toolbox does the probing and passes the results here.

// MARK: - Copy

/// What an item copies, judged from the label of the item that was really chosen.
enum CopyKind: Equatable {
    /// A picture: "Copy Image", "Copiar imagem". Its clipboard must hold a picture type when that can be read.
    case picture
    /// Text, a link or a name: "Copy Link", "Copiar endereço da imagem", "Copy". Only a change of the clipboard is asked for.
    case text
}

enum CopyClassifier {
    /// The kind of copy the label makes, or nil when it does not copy to the clipboard at all ("Copy to Folder", "Save Image").
    static func kind(of label: String) -> CopyKind? {
        let words = Set(label.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter }.map(String.init))
        guard !words.isDisjoint(with: ["copy", "copiar", "copie", "copia"]) else { return nil }
        // Copying into a folder or a place does not touch the clipboard.
        guard words.isDisjoint(with: ["folder", "pasta", "destination", "destino", "arquivo", "file"]) else { return nil }
        let picture = !words.isDisjoint(with: ["image", "imagem", "imagens", "images", "picture", "pictures", "photo", "photos", "foto", "fotos"])
        // "Copy Image Address" and "Copiar endereço da imagem" copy text about the picture, not the picture.
        let text = !words.isDisjoint(with: ["address", "endereco", "enderecos", "link", "url", "texto", "text", "name", "nome",
                                            "path", "caminho", "location", "local", "title", "titulo"])
        return picture && !text ? .picture : .text
    }
}

/// The reply for a copy after the clipboard was looked at. `failed` means the copy is known not to have happened.
struct CopyReply: Equatable {
    var text: String
    var level: ProofLevel
    /// Verified, so earlier doubts about the same kind of copy are settled.
    var settled: Bool
    /// Known not to have happened: the text starts with the usual failure wording.
    var failed: Bool
    /// Not confirmed: accepted, not reached.
    var uncertain: Bool

    static func make(_ verdict: GoalVerdict, kind: CopyKind, label: String, reply: String) -> CopyReply {
        switch verdict {
        case .verified:
            let what = kind == .picture ? "The clipboard holds a picture." : "The clipboard changed."
            return CopyReply(text: "\(reply) \(what)", level: .reached, settled: true, failed: false, uncertain: false)
        case .pending(let why), .refuted(let why):
            return CopyReply(text: "Could not confirm the copy: \(why), after “\(label)”.", level: .asked, settled: false, failed: true, uncertain: false)
        case .unknown(let why):
            return CopyReply(text: "\(reply) Not confirmed: \(why).", level: .asked, settled: false, failed: false, uncertain: true)
        }
    }
}

/// How much of a step is known to have reached the Mac. Accepted is what the driver answered; reached is what was seen afterwards.
enum ProofLevel: Equatable {
    case asked
    case reached
}

// MARK: - Windows and tabs

/// The window a job acts in, as the driver lists it: its process, its window id and its title. The title is the page for a browser
/// (its active tab) and the document for a native app. Only the window list produces it. Asking a window for its elements would start a
/// new snapshot and make the rows the model holds stop working, so identity is never read that way.
struct TargetStamp: Equatable {
    let pid: Int
    let windowID: Int
    let title: String
}

enum StampVerdict: Equatable {
    case same
    /// Which part is no longer the one read: "app", "window" or "page" (the title of the window).
    case changed(String)
    /// Identity cannot be checked now: the window is not listed on screen, or its title cannot be read. Never a reason to act.
    case unverifiable(String)

    var isUnverifiable: Bool {
        if case .unverifiable = self { return true }
        return false
    }
}

enum TargetGuard {
    /// Compares what was read with what can be seen now. A missing window or an unreadable title is unverifiable, never the same.
    /// A title that was never read is not compared: the window id alone then identifies the window.
    static func compare(_ recorded: TargetStamp, _ current: TargetStamp?) -> StampVerdict {
        guard let current else { return .unverifiable("the window can no longer be found") }
        guard recorded.pid == current.pid else { return .changed("app") }
        guard recorded.windowID == current.windowID else { return .changed("window") }
        guard !recorded.title.isEmpty else { return .same }
        guard !current.title.isEmpty else { return .unverifiable("its title can no longer be read") }
        return recorded.title == current.title ? .same : .changed("page")
    }

    /// The takeover ends only when the window the job read before the switch is found again as it was. Any other read leaves it in place.
    static func clearsTakeover(baseline: TargetStamp?, now: TargetStamp) -> Bool {
        guard let baseline else { return false }
        return compare(baseline, now) == .same
    }

    enum Admission: Equatable {
        case admit
        /// The step is refused, and the text says why in the words the rest of the app reads as a failure.
        case refuse(String)
    }

    /// Only a verified same window admits a step. A changed one and one that cannot be checked are both refused.
    static func admit(_ verdict: StampVerdict) -> Admission {
        switch verdict {
        case .same:
            return .admit
        case .changed(let part):
            return .refuse("Blocked: the \(part) changed since it was read, so this would act on something else. Call find again, then act on what it shows.")
        case .unverifiable(let why):
            return .refuse("Blocked: \(why), so the window this would act on cannot be checked. Call find again, then act on what it shows.")
        }
    }

    enum Plan: Equatable {
        /// Nothing to check: a step that does not act on a location, or an ordered step with no reading of this app to protect.
        case skip
        /// The step cannot go on what is known. The model must read the window again first.
        case needReading(String)
        /// The step goes on only if this recorded identity still holds.
        case verify(TargetStamp)
    }

    /// Which identity a step is checked against. A model's step uses what the model was shown, and a model whose identity was lost is held
    /// until it reads again. An ordered step uses what Flux last read, and only for this app: a reading of another app protects nothing here.
    static func plan(exposure: ActExposure, ordered: Bool, observed: TargetStamp?, targetPID: Int?, lost: Bool) -> Plan {
        guard exposure == .checked else { return .skip }
        if ordered {
            guard let observed, observed.pid == targetPID else { return .skip }
            return .verify(observed)
        }
        if lost {
            return .needReading("Blocked: the window or page changed during this job and has not been read again. Call find first, then act on what it shows.")
        }
        guard let observed else {
            return .needReading("Blocked: no window has been read for this job yet. Call find first, so Flux knows which window and page it acts on.")
        }
        return .verify(observed)
    }
}

/// Whether a step acts on the window or page in front, and so is checked before it goes. Reads, scrolling and fresh shortcuts never are.
enum ActExposure: Equatable {
    case none
    case checked
}

enum ActExposureRule {
    /// The model's steps that act on the window or page in front. Before each of them, the window must be the one the model was shown.
    static let modelSteps: Set<String> = ["press", "double_click", "right_click", "type_text", "press_keys", "menu", "context_menu", "mouse", "close_window"]

    /// A key that sends, confirms or closes: a commit, or the closing of a window. A shortcut that only opens or copies is fresh.
    static func isCommitOrClose(key: String?, modifiers: [String]) -> Bool {
        guard let key else { return false }
        if ["return", "enter", "space"].contains(key) { return true }
        if modifiers.contains("ctrl"), ["m", "j"].contains(key) { return true }
        if modifiers.contains("cmd"), ["w", "q"].contains(key) { return true }
        return false
    }

    /// The row steps that refuse a row not in the last listing themselves, before anything is sent. For these the window guard steps aside,
    /// so the refusal keeps its own wording. Any other step with a row not listed is still checked.
    static let rowRefusedByStep: Set<String> = ["press", "double_click", "right_click", "type_text", "press_keys"]

    static func leavesRowRefusalToStep(tool: String, rowGiven: Bool, rowAimed: Bool) -> Bool {
        rowGiven && !rowAimed && rowRefusedByStep.contains(tool)
    }

    static func of(tool: String, ordered: Bool, hasRow: Bool, key: String?, modifiers: [String], mouseAction: String) -> ActExposure {
        if tool == "mouse", mouseAction == "move" { return .none }
        if !ordered { return modelSteps.contains(tool) ? .checked : .none }
        switch tool {
        case "press", "double_click", "right_click": return hasRow ? .checked : .none
        case "type_text", "mouse", "context_menu", "close_window", "menu": return .checked
        case "press_keys": return isCommitOrClose(key: key, modifiers: modifiers) ? .checked : .none
        default: return .none
        }
    }
}

/// Whether a write that uses a value read earlier may go ahead. A stale value must never be written over.
enum WriteBaseline {
    enum Decision: Equatable {
        case proceed
        case refused(String)
    }

    /// `holdsValue` is nil when the field could not be read again.
    static func decide(holdsValue: Bool?, stamp: StampVerdict) -> Decision {
        if case .changed(let part) = stamp { return .refused("the \(part) changed since it was read") }
        switch holdsValue {
        case .some(true): return .proceed
        case .some(false): return .refused("the field changed since it was read")
        case .none: return .refused("the field could not be read again")
        }
    }
}

// MARK: - Hosts

enum HostProof {
    /// The host of an address, lowercased, or nil.
    static func host(of address: String) -> String? {
        URL(string: address.trimmingCharacters(in: .whitespaces))?.host?.lowercased()
    }

    /// Whether a shown host is the asked one, or a subdomain of it. "www." is the same site. Nothing else counts, so a redirect elsewhere does not.
    static func shows(_ shown: String, asked: String) -> Bool {
        let shownHost = normalized(shown), askedHost = normalized(asked)
        guard !shownHost.isEmpty, !askedHost.isEmpty else { return false }
        return shownHost == askedHost || shownHost.hasSuffix("." + askedHost)
    }

    private static func normalized(_ host: String) -> String {
        var text = host.lowercased().trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("www.") { text.removeFirst(4) }
        return text
    }
}

// MARK: - Opening

/// The reply for an app asked to open, after its window was looked for and its place in front was checked.
enum OpenReply {
    static func make(name: String, window: String?, inFront: Bool?) -> (text: String, level: ProofLevel, uncertain: Bool) {
        guard let window else {
            return ("Asked to open \(name). It has no window yet.", .asked, true)
        }
        switch inFront {
        case .some(true): return ("Opened \(name). Its window is “\(window)”. It is in front.", .reached, false)
        case .some(false): return ("Opened \(name). Its window is “\(window)”. It is not in front: it works behind other windows.", .reached, false)
        case .none: return ("Opened \(name). Its window is “\(window)”.", .reached, false)
        }
    }
}
