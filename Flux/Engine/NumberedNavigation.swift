import Foundation

/// A numbered page control ("Página 2", "Page 3") and the local correction to its sibling ("eu pedi a três" → "Página 3").
/// Pure: each rule takes what was seen. Only explicit correction phrases count. A press is remembered only when the page was read before
/// and after it, in the same window, and its address changed. The memory is used only for a short time and only while the window still shows
/// the page the move led to. Nothing is remembered but a hash of the address, and nothing here presses anything.
enum NumberedNavigation {
    /// How long a confirmed move can still be corrected.
    static let ttl: TimeInterval = 60
    /// How recent the reading of the address before a press must be for a change to count as caused by that press.
    static let trustedBefore: TimeInterval = 10
    /// The kinds of control a page number is.
    static let roles: Set<String> = ["Button", "Link", "RadioButton", "MenuItem"]
    static let pageWords: Set<String> = ["pagina", "page", "pag"]

    struct Label: Equatable {
        let prefix: String
        let number: Int
    }

    /// What a reading of the page showed: the app process and window it was of, the hash of the page address (nil when no address is known
    /// for that window), and when that address was read.
    struct Binding: Equatable {
        let pid: Int
        let windowID: Int
        let digest: Int?
        let at: Date
    }

    /// The move last confirmed: the control pressed, the window it was pressed in, the address hashes before and after it, the app and title
    /// of the page it led to, and when that page was read.
    struct Memory: Equatable {
        let label: String
        let prefix: String
        let number: Int
        let pid: Int
        let windowID: Int
        let before: Int
        let after: Int
        let app: String
        let title: String
        let at: Date
    }

    /// One control of the page as it is now.
    struct Candidate: Equatable {
        let label: String
        let role: String
        let enabled: Bool
        let isField: Bool
        let risky: Bool
    }

    /// Numbers said in words, Portuguese and English, cardinal and ordinal. Only what a page would number is here.
    static let numbers: [String: Int] = [
        "primeira": 1, "primeiro": 1, "first": 1,
        "dois": 2, "duas": 2, "segunda": 2, "segundo": 2, "two": 2, "second": 2,
        "tres": 3, "terceira": 3, "terceiro": 3, "three": 3, "third": 3,
        "quatro": 4, "quarta": 4, "quarto": 4, "four": 4, "fourth": 4,
        "cinco": 5, "quinta": 5, "quinto": 5, "five": 5, "fifth": 5,
        "seis": 6, "sexta": 6, "sexto": 6, "six": 6, "sixth": 6,
        "sete": 7, "setima": 7, "setimo": 7, "seven": 7, "seventh": 7,
        "oito": 8, "oitava": 8, "oitavo": 8, "eight": 8, "eighth": 8,
        "nove": 9, "nona": 9, "nono": 9, "nine": 9, "ninth": 9,
        "dez": 10, "decima": 10, "decimo": 10, "ten": 10, "tenth": 10,
    ]

    /// Words of a text, folded (no accents, no capitals), with punctuation left out: "Página 2." is ["pagina", "2"].
    static func tokens(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// A number as a page would write it: digits from 1 to 99, or a word from the list above.
    static func number(_ token: String) -> Int? {
        if let digits = Int(token), (1...99).contains(digits) { return digits }
        return numbers[token]
    }

    /// The label of a numbered page control, and nothing else: exactly a page word and a number ("Página 2", "Pagina dois", "pág. 4").
    /// "Página 2 de 10" or "Ir para a página 2" are not one, and so are never matched.
    static func label(of text: String) -> Label? {
        let words = tokens(text)
        guard words.count == 2, pageWords.contains(words[0]), let number = number(words[1]) else { return nil }
        return Label(prefix: words[0], number: number)
    }

    /// The page number an explicit correction asks for, or nil. Only these whole phrases count:
    /// "não, era a três", "não era a três", "eu pedi a três", "pedi a três", "não, eu pedi a três", and the English "no, the third",
    /// "I asked for the third", "I asked for three". "a página" may come before the number. Anything more in the sentence is not a correction.
    static func correctionNumber(_ text: String) -> Int? {
        var words = tokens(text)
        var negated = false
        if let first = words.first, first == "nao" || first == "no" {
            negated = true
            words.removeFirst()
        }
        let heads: [(words: [String], needsNegation: Bool)] = [
            (["era", "a"], true),
            (["pedi", "a"], false),
            (["eu", "pedi", "a"], false),
            (["i", "asked", "for", "the"], false),
            (["i", "asked", "for"], false),
            (["the"], true),
        ]
        for head in heads where words.starts(with: head.words) && (negated || !head.needsNegation) {
            var rest = Array(words.dropFirst(head.words.count))
            if rest.count == 2, let first = rest.first, pageWords.contains(first) { rest.removeFirst() }
            guard rest.count == 1, let number = number(rest[0]), (1...10).contains(number) else { return nil }
            return number
        }
        return nil
    }

    /// Whether the window still shows the page the move led to: the same app process is in front and is the one the move was made in, the
    /// same window, and the address read last is the one read after the move. A reading older than the move does not count.
    static func sameWindow(_ memory: Memory, now current: Binding?, frontPID: Int?) -> Bool {
        guard let current, let digest = current.digest else { return false }
        return frontPID == memory.pid && current.pid == memory.pid && current.windowID == memory.windowID
            && digest == memory.after && current.at >= memory.at
    }

    /// Whether the page is the one the move led to, as the screen says it now: the same window (see `sameWindow`), the same app and title, and a
    /// browser that is not a chat or private.
    static func sameDocument(_ memory: Memory, now current: Binding?, frontPID: Int?, app: String, title: String, browser: Bool, privateOrChat: Bool) -> Bool {
        sameWindow(memory, now: current, frontPID: frontPID) && app == memory.app && title == memory.title && browser && !privateOrChat
    }

    /// The exact, unique sibling of the remembered move with the corrected number, or nil. A sibling that is disabled, a field, risky, of
    /// another kind, or that matches more than once, is not one: the correction then asks the model as before.
    static func sibling(of memory: Memory, number: Int, candidates: [Candidate], now: Date) -> String? {
        let age = now.timeIntervalSince(memory.at)
        guard number != memory.number, (0...ttl).contains(age) else { return nil }
        let matches = candidates.filter { candidate in
            guard candidate.enabled, !candidate.isField, !candidate.risky, roles.contains(candidate.role),
                  let parsed = label(of: candidate.label) else { return false }
            return parsed.prefix == memory.prefix && parsed.number == number
        }
        guard matches.count == 1 else { return nil }
        return matches[0].label
    }

    /// The memory of a press. It is kept only when the page was read before and after it, both in the same app process and window, both with
    /// an address, and the address changed. The control must be a unique, non-risky numbered one, in a browser that is not a chat or private.
    /// The memory is dated by the reading after the press.
    static func confirmedMove(label: String, role: String, uniqueOnPage: Bool, risky: Bool, before: Binding?, after: Binding?,
                              app: String, title: String, browser: Bool, privateOrChat: Bool) -> Memory? {
        guard let parsed = self.label(of: label), roles.contains(role), uniqueOnPage, !risky, browser, !privateOrChat else { return nil }
        guard let before, let after, let beforeDigest = before.digest, let afterDigest = after.digest else { return nil }
        guard before.pid == after.pid, before.windowID == after.windowID, beforeDigest != afterDigest else { return nil }
        return Memory(label: label, prefix: parsed.prefix, number: parsed.number, pid: after.pid, windowID: after.windowID,
                      before: beforeDigest, after: afterDigest, app: app, title: title, at: after.at)
    }
}
