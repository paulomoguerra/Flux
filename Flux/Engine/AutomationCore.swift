import Foundation

/// Text rules shared by teaching, replay and proactive jobs. Foundation only, so the core can be checked and tested without the app.
enum AutomationText {
    /// Lowercase, no accents, straight quotes, no spaces around, no final punctuation: the form two names are compared in.
    static func fold(_ text: String) -> String {
        let quotes = text.replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2018}", with: "'").replacingOccurrences(of: "\u{2019}", with: "'")
        let plain = quotes.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let spaced = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return spaced.trimmingCharacters(in: CharacterSet(charactersIn: " .!?…\"'"))
    }

    /// One line of text a person can read back, with control characters and separators removed and a length cap.
    static func line(_ text: String, limit: Int = 80) -> String {
        let cleaned = text.unicodeScalars.map { scalar -> Character in
            CharacterSet.controlCharacters.contains(scalar) || scalar == "|" || scalar == "\u{2028}" || scalar == "\u{2029}"
                ? " " : Character(scalar)
        }
        let spaced = String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return spaced.count > limit ? String(spaced.prefix(limit - 1)) + "…" : spaced
    }

    /// A file name made only of lowercase letters, digits and dashes.
    static func slug(_ text: String) -> String {
        let folded = fold(text).map { character -> Character in
            character.isASCII && (character.isLetter || character.isNumber) ? character : "-"
        }
        let joined = String(folded).split(separator: "-").joined(separator: "-")
        let short = String(joined.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return short.isEmpty ? "habilidade" : short
    }

    /// The app part of a name: "Safari", "com.apple.Safari" and "safari" all mean the same app when the bundle is not known.
    static func sameApp(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        return fold(a) == fold(b)
    }
}

/// One step a taught skill runs. Only the app to bring forward and the named control to press: never keys, text or positions.
struct TaughtStep: Equatable, Codable {
    enum Kind: String, Codable, Equatable { case focus, press }
    var kind: Kind
    var app: String
    var bundleID: String
    /// The control's role without its "AX" prefix, as the reader of the window names it. Empty for a focus step.
    var role: String
    /// The control's name as the Mac gave it. Empty for a focus step.
    var label: String

    static func focus(app: String, bundleID: String) -> TaughtStep {
        TaughtStep(kind: .focus, app: AutomationText.line(app, limit: 60), bundleID: AutomationText.line(bundleID, limit: 120), role: "", label: "")
    }

    static func press(app: String, bundleID: String, role: String, label: String) -> TaughtStep {
        TaughtStep(kind: .press, app: AutomationText.line(app, limit: 60), bundleID: AutomationText.line(bundleID, limit: 120),
                   role: AutomationText.line(role, limit: 30), label: AutomationText.line(label, limit: 80))
    }

    /// How the step reads in a preview or a summary.
    func described(pt: Bool) -> String {
        switch kind {
        case .focus: return pt ? "abrir ou trazer \(app)" : "bring \(app) forward"
        case .press: return pt ? "clicar em “\(label)” em \(app)" : "click “\(label)” in \(app)"
        }
    }
}

/// What the words of a request ask for, read without any state. The caller decides whether the moment allows it.
enum AutomationOrder: Equatable {
    case teachStart(name: String?)
    case teachStop
    case teachCancel
    case teachStatus
    /// "o que dá para ensinar?": a factual answer from the local help, with no model.
    case teachHelp
    case skillRun(name: String)
    case skillShow(name: String)
    case skillList
    case skillDelete(name: String)
    case jobCreate(text: String)
    case jobList
    case jobCancel(id: Int?)
    case jobCancelAll
    case yes
    case no
    case preview
}

enum AutomationOrders {
    /// Reads a request. Only explicit phrases count: anything else is left to the rest of Flux.
    static func read(_ text: String) -> AutomationOrder? {
        let said = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?…\n\t"))
        guard !said.isEmpty, said.count <= 300 else { return nil }
        // Only at the start of the request, so an order said in the middle of talk never starts a teaching. Accepted lead-ins:
        // "eu" (I), "presta atenção que" (pay attention that), "Flux," in front, and the English "pay attention" / "listen" / "watch".
        let ptLead = #"(?:flux[,:]?\s+)?presta\s+(?:a\s+)?aten[cç][aã]o[,:]?\s*(?:que\s+)?"#
        let enLead = #"(?:flux[,:]?\s+)?(?:pay attention|listen|watch)[,:]?\s*(?:that\s+)?"#
        if let found = cut(said, #"^(?:eu\s+)?(?:vou|quero|vamos) te ensinar(?:\s+(.*))?$"#)
            ?? cut(said, #"^(?:\#(ptLead))?(?:eu\s+)?(?:vou|quero|vamos) te ensinar(?:\s+(.*))?$"#)
            ?? cut(said, #"^(?:i(?:['’]m| am) going to|i'll|i will|let me|i want to|i'm gonna) teach you(?:\s+(?:how to\s+)?(.*))?$"#)
            ?? cut(said, #"^(?:\#(enLead))?(?:i(?:['’]m| am) going to|i'll|i will|let me|i want to|i'm gonna) teach you(?:\s+(?:how to\s+)?(.*))?$"#)
            ?? cut(said, #"^teach you(?:\s+(?:how to\s+)?(.*))?$"#) {
            let name = clean(found[0]).replacingOccurrences(of: #"^(?:a|o|as|os|como|um|uma|how to)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            return .teachStart(name: name.isEmpty ? nil : name)
        }
        if matches(said, #"^(?:eu\s+)?(?:terminei|acabei|pronto|pode parar) de ensinar$|^(?:pode )?para de aprender$|^fim do ensino$|^(?:i'?m|i am) (?:done|finished) teaching(?: you)?$|^stop teaching(?: me)?$|^(?:done|finished) teaching$"#) {
            return .teachStop
        }
        if matches(said, #"^(?:cancela|cancele|esquece|descarta|descarte) (?:o |este |esse )?ensino$|^(?:cancel|forget|discard) (?:the |this )?teaching$"#) { return .teachCancel }
        if matches(said, #"^o que (?:d[aá] (?:para|pra)|eu posso|voc[eê] pode|vc pode) (?:ensinar|aprender|te ensinar)$|^como (?:eu )?(?:te )?ensino$|^como funciona (?:o )?ensino$|^what can i teach(?: you)?$|^what can you learn$|^how (?:do|can) i teach you$|^how does teaching work$"#) { return .teachHelp }
        if matches(said, #"^o que (?:voce|você|vc) (?:anotou|aprendeu|ja anotou)(?: até agora| ate agora)?$|^what have you (?:noted|recorded|learned)(?: so far)?$"#) { return .teachStatus }
        if let found = cut(said, #"^(?:usa|use|executa|executar|roda|rode|usar) (?:a )?habilidade (.+)$"# ) ?? cut(said, #"^(?:run|use) (?:the )?(?:taught )?skill (.+)$"#) {
            return .skillRun(name: clean(found[0]))
        }
        if let found = cut(said, #"^(?:mostra|mostre|mostrar) (?:a )?habilidade (.+)$"#) ?? cut(said, #"^show (?:me )?(?:the )?(?:taught )?skill (.+)$"#) {
            return .skillShow(name: clean(found[0]))
        }
        if matches(said, #"^(?:quais|que) habilidades (?:voce|você|vc) (?:aprendeu|tem|ensinou)$|^(?:list|show) (?:my |the )?(?:taught )?skills$"#) { return .skillList }
        if let found = cut(said, #"^(?:apaga|apague|exclui|exclua) (?:a )?habilidade (.+)$"#) ?? cut(said, #"^(?:delete|forget) (?:the )?(?:taught )?skill (.+)$"#) {
            return .skillDelete(name: clean(found[0]))
        }
        if matches(said, #"^(?:lista|liste|mostra|mostre) (?:as |minhas )?automa[cç][oõ]es$|^(?:list|show) (?:my )?automations$"#) { return .jobList }
        if matches(said, #"^(?:para|pare|cancela|cancele) (?:todas as |todas )?automa[cç][oõ]es$|^cancel (?:all )?automations$"#) { return .jobCancelAll }
        if let found = cut(said, #"^(?:cancela|cancele|para|pare) (?:a |as )?automa[cç][aã]o(?: (\d+))?$"#) ?? cut(said, #"^cancel automation(?: (\d+))?$"#) {
            return .jobCancel(id: Int(found[0]))
        }
        if let found = cut(said, #"^(?:cria|crie|create|make) (?:uma |an? )?automa[cç][aã]o:?\s*(.+)$"#) ?? cut(said, #"^automa[cç][aã]o:?\s+(.+)$"#) ?? cut(said, #"^automation:?\s+(.+)$"#) {
            return .jobCreate(text: clean(found[0]))
        }
        // Only explicit words count: "continua" or "go ahead" could be said without meaning to save a skill.
        if matches(said, #"^(?:pode|pode sim|sim|pode clicar|yes|save it|guarda|guardar|pode guardar|salva|salvar)$"#) { return .yes }
        if matches(said, #"^(?:n[aã]o|no|descarta|descarte|nao guarda|don'?t save|discard|para|parar|stop|cancela|cancele)$"#) { return .no }
        if matches(said, #"^(?:mostra a previa|mostre a previa|previa|prévia|preview|mostra o que vai fazer)$"#) { return .preview }
        return nil
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?…\"'“”‘’«»"))
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func cut(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<max(match.numberOfRanges, 1)).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}

/// Asking for a download, an app that closes or an app coming back, without the word "automação": "quando o download terminar, me avisa",
/// "me avisa quando o download terminar", "when the download finishes, let me know", "let me know when the download finishes".
/// A window is not here: the window watch that already exists answers those.
enum AutomationNatural {
    /// The request as it was said: its trigger, the words after the comma, and whether it asked for something ("me avisa", "let me know",
    /// or words after the comma). A trigger the automations own is never left to the window watch, even when its words are not allowed.
    static func parse(_ text: String) -> (spec: JobSpec, words: String?, asked: Bool)? {
        let said = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?…\n\t"))
        guard !said.isEmpty, said.count <= 200 else { return nil }
        // "me avisa quando o download terminar", "let me know when the download finishes".
        if let trigger = cut(said, #"(?i)^(?:me )?(?:avisa|avise|avisar|fala|fale|diz|diga|notifica|notifique) (?:me )?(?:quando|assim que) (.+)$"#)
            ?? cut(said, #"(?i)^(?:let me know|tell me|notify me|alert me) (?:when|once|as soon as) (.+)$"#) {
            guard let read = owned(JobSpec.read("quando " + trigger[0])) else { return nil }
            return (read.spec, read.words, asked: true)
        }
        // "quando o download terminar, me avisa", "when the download finishes, let me know", and the bare "quando o download terminar".
        let folded = AutomationText.fold(said)
        guard folded.hasPrefix("quando ") || folded.hasPrefix("when ") else { return nil }
        guard let read = owned(JobSpec.read(said)) else { return nil }
        return (read.spec, read.words, asked: read.words != nil)
    }

    /// Whether the automations answer the request, so that no window watch takes it.
    static func owns(_ text: String) -> Bool { parse(text) != nil }

    /// The request to act on: it asked for a notice, or it has words after the event. A bare statement is left to the rest of Flux.
    static func read(_ text: String) -> (spec: JobSpec, words: String?)? {
        guard let parsed = parse(text), parsed.asked else { return nil }
        return (parsed.spec, parsed.words)
    }

    /// Only the three kinds the automations own. A window is answered by the window watch.
    private static func owned(_ read: (spec: JobSpec, followUp: String?)?) -> (spec: JobSpec, words: String?)? {
        guard let read else { return nil }
        switch read.spec {
        case .download, .processEnded, .returned: return (read.spec, read.followUp)
        case .windowFinished, .windowError: return nil
        }
    }

    private static func cut(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return [String(text[range])]
    }
}
