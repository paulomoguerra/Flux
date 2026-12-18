import Foundation

/// A question Flux asks aloud before a risky action, in both languages it speaks.
struct ConfirmPrompt: Equatable {
    let en: String
    let pt: String
    func text(_ lang: Lang) -> String { lang == .pt ? pt : en }
}

enum Risk: Equatable {
    case safe
    case confirm(ConfirmPrompt)
    case block(String)
}

/// What the gate knows about the control an action is aimed at.
struct GateContext {
    var appName: String?
    var bundleID: String?
    /// The window's title, which tells a message site from any other.
    var title = ""
    /// What an open sheet or dialog says, empty when there is none.
    var dialogText = ""
    var rowLabel: (Int) -> String? = { _ in nil }
    var rowExists: (Int) -> Bool = { _ in false }
    /// A sheet, alert or panel is open in the app, so Return or Space would press its default button.
    var dialogOpen = false
}

/// Tells the weighty actions (send, delete, buy, install…) from the rest, in code and not by asking a model.
/// What the user ordered is done without a question. A question is left for one case: a brain that reads pages and messages
/// wants something weighty the user did not ask for.
enum SafetyGate {
    static let riskyWords: [String] = [
        // English
        "send", "delete", "remove", "erase", "trash", "discard", "buy", "purchase", "pay", "checkout", "place order",
        "subscribe", "unsubscribe", "transfer", "submit", "publish", "post", "tweet", "share", "sign out", "log out",
        "reset", "format", "uninstall", "install", "allow", "accept", "agree", "authorize", "confirm", "empty",
        "don't save", "shut down", "restart", "revoke", "merge", "deploy", "donate", "book now",
        // Portuguese
        "enviar", "apagar", "excluir", "remover", "deletar", "lixo", "descartar", "comprar", "pagar", "pagamento",
        "finalizar", "pedido", "assinar", "cancelar assinatura", "transferir", "publicar", "postar", "compartilhar",
        "sair da conta", "encerrar sessão", "redefinir", "formatar", "desinstalar", "instalar", "permitir", "aceitar",
        "concordo", "autorizar", "confirmar", "esvaziar", "não salvar", "desligar", "reiniciar", "revogar", "doar",
        "reservar", "pix",
        // Ringing someone by accident cannot be taken back either.
        "ligacao", "chamada", "voice call", "video call", "facetime",
    ]

    private static let messagingApps = [
        "mail", "messages", "mensagens", "whatsapp", "slack", "telegram", "discord", "teams", "signal", "outlook",
        "spark", "superhuman", "messenger",
    ]
    private static let terminalApps = ["terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "wezterm"]
    private static let browsers = [
        "safari", "chrome", "brave", "firefox", "arc", "edge", "opera", "vivaldi", "orion", "zen", "duckduckgo", "browser",
    ]

    private static let backingOut: Set<String> = ["cancelar", "cancel", "fechar", "close", "voltar", "back", "agora nao", "not now", "nao", "no"]
    static func backsOut(_ label: String) -> Bool { backingOut.contains(QuickCommand.normal(label)) }

    /// The same for a page in a browser, which only its title tells.
    static func isPrivate(app: String, title: String) -> Bool {
        isPrivate(app) || writesToPeople(title) || SystemTurn.isChatApp(app) || isBrowser(app) && AppIndex.fold(title).contains(
            /\b(?:gmail|e-?mail|inbox|caixa de entrada|outlook|banco|bank\w*|itau|bradesco|nubank|santander|caixa|inter|extrato|fatura|cartao|pix|senhas?|passwords?|login|sign in|entrar|checkout|pagamento|payment|saude|health|exame|laudo|prontuario|imposto|gov\.br|whatsapp|messenger|direct|mensagens|messages|chat)\b/)
    }

    /// Where even the names of things are nobody else's business.
    static func isPrivate(_ app: String) -> Bool {
        AppIndex.fold(app).contains(/1password|bitwarden|keychain|chaves|senhas|passwords|mail|outlook|spark|banco|bank|nubank|itau|bradesco|saude|health/)
    }

    static func isTerminal(_ app: String) -> Bool { terminalApps.contains { app.lowercased().contains($0) } }

    static func isBrowser(_ app: String) -> Bool { !Set(QuickCommand.normal(app).split(separator: " ").map(String.init)).isDisjoint(with: browsers) }

    /// One reading of a key request, shared by the gate and by the code that sends the keys,
    /// so the gate can never judge a different combination from the one that is pressed.
    struct KeyCombo: Equatable {
        var modifiers: [String]
        var key: String?
    }

    private static let keyAliases: [String: String] = [
        "enter": "return", "esc": "escape", "backspace": "delete", "del": "delete", "command": "cmd", "control": "ctrl",
        "plus": "=", "minus": "-", "opt": "option", "alt": "option", "⌘": "cmd", "⌥": "option", "⌃": "ctrl", "⇧": "shift", "spacebar": "space",
        "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right", "pgup": "pageup", "pgdn": "pagedown",
        "↩": "return", "⏎": "return", "⌫": "delete", "⌦": "forwarddelete", "⎋": "escape", "␣": "space", "ctl": "ctrl",
    ]
    private static let modifierNames: Set<String> = ["cmd", "shift", "option", "ctrl", "fn"]

    static func parseKeys(_ keys: String) -> KeyCombo {
        // In “cmd+,” and “cmd+-” the last sign is the key, not one more separator.
        var keys = keys.lowercased().trimmingCharacters(in: .whitespaces), sign: String?
        if keys.count > 1, let last = keys.last, "+-,".contains(last), let before = keys.dropLast().last, "+- ".contains(before) {
            // “plus” is the key with “=” on it.
            sign = last == "+" ? "=" : String(last)
            keys = String(keys.dropLast(2))
        }
        let parts = keys
            .split(whereSeparator: { $0 == "+" || $0 == " " || $0 == "-" || $0 == "," })
            .map { keyAliases[String($0)] ?? String($0) }
        return KeyCombo(modifiers: parts.filter(modifierNames.contains), key: parts.first { !modifierNames.contains($0) } ?? sign)
    }

    static func isRisky(label: String) -> Bool {
        let folded = label.replacingOccurrences(of: "\u{2019}", with: "'")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return riskyWords.contains { word in
            let needle = word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            return containsWord(folded, needle)
        }
    }

    /// Whole-word match, so "post" does not fire on "postpone" and "order" not on "border".
    private static func containsWord(_ text: String, _ word: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: word, range: searchStart..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            let boundaryBefore = before.map { !$0.isLetter } ?? true
            let boundaryAfter = after.map { !$0.isLetter } ?? true
            if boundaryBefore && boundaryAfter { return true }
            searchStart = range.upperBound
        }
        return false
    }

    static func assess(tool: String, args: [String: JSONValue], context: GateContext) -> Risk {
        let app = context.appName ?? "the app"
        let appKey = "\(context.appName ?? "") \(context.bundleID ?? "")".lowercased()

        switch tool {
        case "press", "double_click", "right_click":
            guard let row = args["row"]?.intValue, context.rowExists(row) else { return .safe }
            let label = (context.rowLabel(row) ?? "").trimmingCharacters(in: .whitespaces)
            // "OK" in "Apagar todo o histórico?" deletes, whatever the button is called.
            if tool != "right_click", !backsOut(label), isRisky(label: context.dialogText) {
                return .confirm(.init(
                    en: "\(app) asks: “\(context.dialogText.prefix(160))”. Should I press \"\(label)\"?",
                    pt: "O \(app) pergunta: “\(context.dialogText.prefix(160))”. Posso apertar \"\(label)\"?"))
            }
            // A context menu only opens; what is chosen in it is judged on its own.
            if tool == "right_click" { return .safe }
            if isRisky(label: label) {
                return .confirm(.init(
                    en: "Should I press \"\(label)\" in \(app)?",
                    pt: "Posso apertar \"\(label)\" no \(app)?"))
            }
            return .safe

        // Named by the brain from what it sees. "Enviar" drawn on a picture sends as much as any other.
        case "mouse", "context_menu":
            if args["action"]?.stringValue == "move" { return .safe }
            // With a row, the name that counts is the one that is there.
            let label = args["row"]?.intValue.flatMap { tool == "mouse" ? context.rowLabel($0) : nil } ?? args[tool == "mouse" ? "what" : "item"]?.stringValue ?? ""
            if isRisky(label: label) || tool == "mouse" && !backsOut(label) && isRisky(label: context.dialogText) {
                return .confirm(.init(en: "Should I click \"\(label)\" in \(app)?", pt: "Posso clicar em \"\(label)\" no \(app)?"))
            }
            return .safe

        case "menu":
            let path = args["path"]?.stringValue ?? ""
            if isRisky(label: path) {
                return .confirm(.init(
                    en: "Should I run the menu item \(path) in \(app)?",
                    pt: "Posso usar o menu \(path) no \(app)?"))
            }
            return .safe

        case "press_keys":
            let combo = parseKeys(args["keys"]?.stringValue ?? "")
            let key = combo.key ?? ""
            let hasCommand = combo.modifiers.contains("cmd")
            let hasControl = combo.modifiers.contains("ctrl")
            // Control-M and Control-J are Return to a terminal.
            let isReturn = key == "return" || (hasControl && (key == "m" || key == "j"))
            let isSpace = key == "space"
            let isDelete = key == "delete" || key == "forwarddelete"
            if context.dialogOpen && (isReturn || isSpace) {
                // The brain can read which button it means, so this is for it to solve and not for the user.
                return .block("A dialog is open in \(app). Read it with find and press its button by name.")
            }
            if isReturn && messagingApps.contains(where: appKey.contains) {
                return .confirm(.init(
                    en: "Pressing Return in \(app) may send the message. Go ahead?",
                    pt: "Apertar Enter no \(app) pode enviar a mensagem. Posso?"))
            }
            if isReturn && terminalApps.contains(where: appKey.contains) {
                return .confirm(.init(
                    en: "Pressing Return in \(app) will run the command. Go ahead?",
                    pt: "Apertar Enter no \(app) vai executar o comando. Posso?"))
            }
            if isReturn && browsers.contains(where: appKey.contains) {
                return .confirm(.init(
                    en: "Pressing Return in \(app) may submit a form or send a message. Go ahead?",
                    pt: "Apertar Enter no \(app) pode enviar um formulário ou uma mensagem. Posso?"))
            }
            if isReturn && hasCommand {
                return .confirm(.init(
                    en: "Command Return usually sends or submits in \(app). Go ahead?",
                    pt: "Command Enter costuma enviar no \(app). Posso?"))
            }
            if key == "d" && hasCommand && combo.modifiers.contains("shift") && messagingApps.contains(where: appKey.contains) {
                return .confirm(.init(
                    en: "That shortcut sends the message in \(app). Go ahead?",
                    pt: "Esse atalho envia a mensagem no \(app). Posso?"))
            }
            if isDelete {
                return .confirm(.init(
                    en: "That key can delete things in \(app). Go ahead?",
                    pt: "Essa tecla pode apagar coisas no \(app). Posso?"))
            }
            return .safe

        case "type_text":
            let text = args["text"]?.stringValue ?? ""
            let hasNewline = text.contains(where: \.isNewline)
            let sendsOnNewline = (messagingApps + terminalApps + browsers).contains(where: appKey.contains)
            if hasNewline && sendsOnNewline {
                return .confirm(.init(
                    en: "That text has a line break, which sends or runs it in \(app). Go ahead?",
                    pt: "Esse texto tem quebra de linha, o que envia ou executa no \(app). Posso?"))
            }
            return .safe

        // A shortcut can do anything, and its name is all there is to judge it by.
        case "run_shortcut":
            let name = args["name"]?.stringValue ?? ""
            guard !shortcutRisk(name).isEmpty else { return .safe }
            return .confirm(.init(en: "Should I run the shortcut \(name)?", pt: "Posso rodar o atalho \(name)?"))

        case "apple_change":
            let tool = args["tool"]?.stringValue ?? ""
            guard !deletes(tool, args["arguments"]?.stringValue ?? "") else { return .confirm(.init(en: "Should I delete that (\(tool))?", pt: "Posso apagar isso (\(tool))?")) }
            return .safe

        case "open_url":
            let url = (args["url"]?.stringValue ?? "").lowercased()
            if url.contains("://") && !url.hasPrefix("http://") && !url.hasPrefix("https://") {
                return .block("Only http and https addresses can be opened.")
            }
            return .safe

        default:
            return .safe
        }
    }

    /// The weighty words in a shortcut's name, in their plain form: "Apaga capturas" says the same as "Apagar capturas". Empty when it has none.
    private static func shortcutRisk(_ name: String) -> String {
        let folded = AppIndex.fold(name)
        let words = folded.split { !$0.isLetter && $0 != "'" }.map(String.init)
        var found = riskyWords.map { AppIndex.fold($0) }.filter { containsWord(folded, $0) }
        for word in words {
            if let base = ["limpa": "apagar", "limpe": "apagar", "limpar": "apagar", "clear": "delete", "clean": "delete"][word] { found.append(base) }
            if sending.contains(word) { found.append("enviar") }
            found += riskyWords.map { AppIndex.fold($0) }.filter { !$0.contains(" ") && Words.same(word, $0) }
        }
        // Turning off a light is not shutting down the Mac.
        if !folded.contains(/\b(?:i?mac\w*|computador|computer|notebook|laptop)\b/) { found.removeAll { $0 == "desligar" } }
        return Set(found).sorted().joined(separator: " ")
    }

    // MARK: - What was ordered

    private static let sending = ["envia", "envie", "enviar", "manda", "mande", "mandar", "send", "posta", "poste", "publica", "publique", "post", "publish", "submit", "responde", "responda", "reply"]
    private static let deleting = ["apaga", "apague", "apagar", "exclui", "exclua", "excluir", "remove", "remova", "deleta", "delete", "joga", "jogue", "descarta", "descarte", "tira", "tire", "discard",
                                   "erase", "trash", "limpa", "limpe", "esvazia", "esvazie"]
    private static let intents: [(label: [String], said: [String])] = [
        (["enviar", "send", "publicar", "postar", "post", "publish", "tweet", "submit", "responder"], sending),
        (["apagar", "excluir", "remover", "deletar", "lixo", "descartar", "delete", "remove", "erase", "trash", "discard", "esvaziar", "empty"], deleting),
        (["ligacao", "chamada", "call", "facetime"], ["telefona", "call", "facetime"]),
        (["comprar", "pagar", "buy", "purchase", "pay", "checkout", "finalizar", "pedido", "order", "pix", "transferir", "transfer", "reservar", "book"],
         ["compra", "compre", "comprar", "paga", "pague", "pagar", "buy", "pay", "finaliza", "pede", "order", "transfere", "transfira", "reserva", "book"]),
    ]

    private static let things: Set<String> = ["lixo", "trash", "pagamento", "pedido", "pix", "checkout", "ligacao", "chamada"]
    private static let joining: Set<String> = ["de", "da", "do", "o", "a", "now", "order", "in", "out", "up"]

    /// Whether the request itself asks for what a weighty control does: by its weighty word in any form ("instala" for Instalar) or by one
    /// that means the same ("joga fora" for Descartar). Sharing only the object is not enough: "abre o pedido" is not "Finalizar pedido",
    /// and neither is a word that merely starts alike: "compara" is not "Comprar".
    static func asks(_ request: String, for label: String) -> Bool {
        let said = Negation.wanted(in: request)
        let all = QuickCommand.normal(request).split(separator: " ").map(String.init)
        let folded = QuickCommand.normal(label.replacingOccurrences(of: "\u{2019}", with: "'"))
        let terms = riskyWords.map { AppIndex.fold($0) }.filter { containsWord(folded, $0) }
        guard !terms.isEmpty else { return true }
        let acts = terms.filter { !things.contains($0) }
        let named = (acts.isEmpty ? terms : acts).contains { term in
            let words = term.split(separator: " ").map(String.init)
            // "Não salvar" is asked for by "fecha sem salvar", and by nothing that does not say no.
            let refusing = words.contains { Negation.isNo($0) || $0 == "don't" }
            guard !refusing || all.contains(where: Negation.isNo) else { return false }
            return words.filter { !Negation.isNo($0) && $0 != "don't" && !joining.contains($0) }.allSatisfy { word in (refusing ? all : said).contains { Words.same($0, word) } }
        }
        let parts = Set(folded.split(separator: " ").map(String.init))
        // "Liga pro Murilo" rings someone; "liga a luz" does not.
        if !parts.isDisjoint(with: ["ligacao", "chamada", "facetime"]), !Set(said).isDisjoint(with: ["liga", "ligue", "ligar"]), !Set(said).isDisjoint(with: ["pra", "para", "pro"]) { return true }
        return named || intents.contains { !parts.isDisjoint(with: $0.label) && !Set(said).isDisjoint(with: $0.said) }
    }

    /// Whether the user ordered this, so it needs no question.
    static func ordered(_ request: String, tool: String, args: [String: JSONValue], context: GateContext) -> Bool {
        guard !Negation.refuses(request) else { return false }
        switch tool {
        case "press", "double_click":
            let label = args["row"]?.intValue.flatMap(context.rowLabel) ?? ""
            return asks(request, for: label) && asks(request, for: context.dialogText)
        case "menu": return asks(request, for: args["path"]?.stringValue ?? "")
        case "mouse": return asks(request, for: args["row"]?.intValue.flatMap(context.rowLabel) ?? args["what"]?.stringValue ?? "") && asks(request, for: context.dialogText)
        case "context_menu": return asks(request, for: args["item"]?.stringValue ?? "")
        case "apple_change":
            return !deletes(args["tool"]?.stringValue ?? "", args["arguments"]?.stringValue ?? "") || !Set(Negation.wanted(in: request)).isDisjoint(with: deleting + cancelling)
        case "run_shortcut": return asks(request, for: shortcutRisk(args["name"]?.stringValue ?? ""))
        case "press_keys", "type_text":
            let said = Set(Negation.wanted(in: request))
            let key = tool == "press_keys" ? parseKeys(args["keys"]?.stringValue ?? "").key ?? "" : "return"
            if key == "delete" || key == "forwarddelete" { return !said.isDisjoint(with: deleting) }
            let appKey = "\(context.appName ?? "") \(context.bundleID ?? "")".lowercased()
            var wanted = sending
            if terminalApps.contains(where: appKey.contains) { wanted = ["roda", "rode", "rodar", "executa", "execute", "executar", "run"] }
            else if browsers.contains(where: appKey.contains), !writesToPeople(context.title) {
                wanted += ["pesquisa", "pesquise", "procura", "procure", "busca", "busque", "search", "abre", "abra", "entra", "acha", "ache", "find", "open"]
            }
            return !said.isDisjoint(with: wanted + ["enter", "return"])
        default: return false
        }
    }

    /// A page where Return sends what was typed to someone.
    static func writesToPeople(_ title: String) -> Bool {
        let title = " \(AppIndex.fold(title).replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)) "
        return (messagingApps + ["gmail", "instagram", "facebook", "linkedin", "twitter", "x", "threads", "reddit", "chat", "inbox", "caixa de entrada"]).contains { title.contains(" \($0) ") }
    }

    /// By its name, or because it writes over what is there.
    static func asksToDrag(_ request: String) -> Bool {
        !Set(Negation.wanted(in: request)).isDisjoint(with: ["arrasta", "arraste", "arrastar", "puxa", "puxe", "puxar", "move", "mova", "mover", "leva", "leve", "levar", "joga", "jogue", "jogar", "solta", "solte", "soltar",
                                                                "desliza", "deslize", "deslizar", "seleciona", "selecione", "selecionar", "aumenta", "diminui", "redimensiona", "coloca", "coloque", "bota", "drag", "pull", "drop", "slide", "select", "resize"])
    }

    private static func deletes(_ tool: String, _ arguments: String) -> Bool {
        tool.lowercased().contains(/delete|remove|trash|erase|purge/) || arguments.lowercased().contains(/"(?:overwrite|replace|force)"\s*:\s*true/)
    }
    private static let cancelling = ["cancela", "cancele", "cancelar", "desmarca", "desmarque", "desmarcar", "risca", "cancel", "desfaz", "desfaca", "desfazer", "undo"]

    /// Whether the user ordered a change to something that exists: moving, correcting, renaming or removing it.
    static func asksToChange(_ request: String) -> Bool {
        guard !Negation.refuses(request) else { return false }
        return !Set(Negation.wanted(in: request)).isDisjoint(with: deleting + cancelling + [
            "muda", "mude", "mudar", "troca", "troque", "trocar", "passa", "passe", "passar", "move", "mova", "mover", "adia", "adie", "adiar", "remarca", "remarque", "remarcar",
            "corrige", "corrija", "corrigir", "atualiza", "atualize", "atualizar", "edita", "edite", "editar", "altera", "altere", "alterar", "renomeia", "renomeie", "renomear",
            "coloca", "coloque", "colocar", "bota", "bote", "adiciona", "adicione", "adicionar", "arruma", "arrume", "arrumar", "acrescenta", "acrescente", "substitui", "substitua", "marca", "marque", "salva", "salve",
            "change", "move", "update", "edit", "rename", "fix", "reschedule", "postpone", "add", "put", "set", "replace", "save",
        ])
    }

    static func isWeightyWord(_ word: String) -> Bool { sending.contains(word) || deleting.contains(word) || isRisky(label: word) }

    enum Answer { case yes, no, unclear }

    /// Reads a spoken or typed reply to a confirmation question.
    /// Yes needs a plain affirmative and nothing else: every word has to belong to a small vocabulary of
    /// agreement. "Ok, I changed my mind" or a new request is not a yes. Unclear never proceeds.
    static func parseAnswer(_ text: String) -> Answer {
        let folded = text.replacingOccurrences(of: "\u{2019}", with: "'")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "'", with: "")
        let words = folded.split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard !words.isEmpty else { return .unclear }

        let no: Set<String> = ["no", "nao", "nope", "not", "cancel", "cancela", "cancelar", "cancele", "stop", "pare", "parar",
                               "negativo", "nunca", "dont", "jamais", "never", "wait", "espera", "espere", "deixa", "esquece", "forget"]
        // "Para" alone stops; in "sim, manda para ela" it only joins words.
        if words == ["para"] || !Set(words).isDisjoint(with: no) { return .no }
        guard !text.contains("?") else { return .unclear }

        let strong: Set<String> = ["yes", "yeah", "yep", "sim", "pode", "confirma", "confirmo", "confirmar", "confirmado", "ok", "okay",
                                   "claro", "sure", "positivo", "afirmativo", "affirmative", "certo", "beleza"]
        let filler: Set<String> = ["please", "por", "favor", "go", "ahead", "vai", "em", "frente", "manda", "ver", "do", "it", "faz",
                                   "fazer", "ir", "para", "pra", "ela", "ele", "envia", "isso", "mesmo", "that", "thats", "right", "correct", "correto", "exato", "e", "sim"]
        guard words.allSatisfy({ strong.contains($0) || filler.contains($0) }) else { return .unclear }
        let phrases = ["go ahead", "vai em frente", "manda ver", "do it", "faz isso", "isso mesmo", "thats right"]
        let joined = words.joined(separator: " ")
        if !Set(words).isDisjoint(with: strong) || phrases.contains(where: joined.contains) { return .yes }
        return .unclear
    }
}
