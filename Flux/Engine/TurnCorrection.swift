import Foundation

/// "Não, na verdade abre o Brave", said while Flux still works on "abre o Safari". Gives the order that takes the place of the
/// one under way, or nil when the sentence is anything else. Text in, text out: it stops nothing and runs nothing.
///
/// Every doubt is nil, because a wrong yes stops work nobody asked to stop. A nil takes the usual path, where `Correction` reads
/// repeated verbs ("não, escreve terça") and `HandsFree.isStop` reads stops.
///
/// What it accepts, after a marker at the very start of the sentence:
/// - a whole order from `orders`, whatever the verb before was;
/// - a direction, only after a scroll: "não, pra cima" gives "rola pra cima";
/// - a name, only after an order to open: "não, o WhatsApp" gives "abre o WhatsApp".
///
/// Limits:
/// - The caller answers for the previous order still running, and gives its age in seconds. Pass what `read` gave as `previous` next time.
/// - Sending, writing, clicking, deleting and paying are never given back, even when said in full. Those verbs take the usual path.
/// - After an order to write, dictate or send, everything is nil: the sentence may be the message itself.
/// - "Não abre o Brave" without a pause is a refusal, also when the recognizer only dropped the comma.
/// - "Opa", "espera" and "aliás" alone do not count, since they also greet, hold and add. They may stand beside a marker.
/// - The order may still be impossible ("abre o portão"). The usual parsing and `SafetyGate` apply to what comes back.
enum TurnCorrection {
    /// Past this, "não, pra cima" is about something else. The same 20 seconds the Conductor gives `Correction`.
    static let window: TimeInterval = 20

    static func read(_ text: String, previous: String, age: TimeInterval) -> String? {
        guard age.isFinite, age >= 0, age <= window, !text.contains("?") else { return nil }
        let before = order(in: words(of: previous))
        guard !before.isEmpty, before.allSatisfy({ !dictating.contains($0.folded) }) else { return nil }
        guard let opening = marker(in: words(of: text)) else { return nil }

        var rest = opening.rest
        // "Não, era pra abrir o Brave", "I meant to open Brave".
        if rest.count > 1, ["e", "era"].contains(rest[0].folded), ["pra", "para"].contains(rest[1].folded) { rest.removeFirst() }
        if rest.count > 1, ["pra", "para", "to"].contains(rest[0].folded), orders.contains(rest[1].folded) { rest.removeFirst() }
        rest = withoutCourtesy(rest)
        guard let first = rest.first, let last = rest.last, rest.count <= 12, rest.allSatisfy({ !doubtful.contains($0.folded) }) else { return nil }
        let said = String(text[first.range.lowerBound..<last.range.upperBound])

        if let way = direction(of: rest) {
            guard let now = scrolling(before), now != way else { return nil }
            let verb = rest.contains { ["up", "down", "top", "bottom"].contains($0.folded) } ? "scroll" : "rola"
            return "\(verb) \(said)"
        }
        // Without a pause only a direction gets this far: "não pra cima" after "rola pra baixo" has no other reading.
        guard opening.paused else { return nil }
        let found: String
        if isOrder(rest, after: before) {
            found = said
        } else if let verb = named(rest, meant: opening.meant, after: before) {
            found = "\(verb) \(said)"
        } else { return nil }
        // The same order again changes nothing, so the one under way goes on.
        return words(of: found).map(\.folded) == before.map(\.folded) ? nil : found
    }

    // MARK: Words

    private struct Word {
        let folded: String
        let isCapitalized: Bool
        /// Without the punctuation around it.
        let range: Range<String.Index>
        /// A comma, a period or a dash comes right after.
        var pause: Bool
    }

    private static func words(of text: String) -> [Word] {
        var found: [Word] = []
        for piece in text.split(whereSeparator: { $0.isWhitespace }) {
            guard let start = piece.firstIndex(where: { $0.isLetter || $0.isNumber }),
                  let end = piece.lastIndex(where: { $0.isLetter || $0.isNumber }) else {
                // A dash standing alone is a pause.
                if !found.isEmpty { found[found.count - 1].pause = true }
                continue
            }
            let range = start..<text.index(after: end)
            let folded = text[range].replacingOccurrences(of: "\u{2019}", with: "'").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            found.append(Word(folded: folded, isCapitalized: text[start].isUppercase, range: range, pause: range.upperBound < piece.endIndex))
        }
        return found
    }

    /// The order without the name, the courtesy and the "pode" around it.
    private static func order(in words: [Word]) -> [Word] {
        var words = withoutCourtesy(words)
        while let first = words.first, ["flux", "pode", "please", "por", "favor"].contains(first.folded) { words.removeFirst() }
        return words
    }

    private static func withoutCourtesy(_ words: [Word]) -> [Word] {
        var words = words
        while let tail = courtesy.first(where: { ends(words, with: $0) }) { words.removeLast(tail.count) }
        return words
    }

    private static func starts(_ words: [Word], with phrase: [String]) -> Bool { words.prefix(phrase.count).map(\.folded) == phrase }
    private static func ends(_ words: [Word], with phrase: [String]) -> Bool { words.count > phrase.count && words.suffix(phrase.count).map(\.folded) == phrase }

    // MARK: The marker

    private struct Opening {
        var rest: [Word]
        /// False for a "não" that ran into the next word, which refuses instead of correcting.
        var paused: Bool
        /// "Quis dizer", "I meant": what follows may be only a name.
        var meant: Bool
    }

    /// Markers pile up: "não, não, na verdade…". Only the ones at the very start count; one in the middle belongs to what is being said.
    private static func marker(in words: [Word]) -> Opening? {
        var rest = words
        if rest.first?.folded == "flux" { rest.removeFirst() }
        var found = false, meant = false
        while let first = rest.first {
            if let phrase = (meaning + turning).first(where: { starts(rest, with: $0) }) {
                found = true
                meant = meant || meaning.contains(phrase)
                rest.removeFirst(phrase.count)
            } else if denials.contains(first.folded) {
                let next = Array(rest.dropFirst())
                if first.pause || (meaning + turning).contains(where: { starts(next, with: $0) }) {
                    found = true
                    rest = next
                } else {
                    // "No topo" is Portuguese for a place, so only "não" may lack its comma here.
                    guard first.folded == "nao", direction(of: withoutCourtesy(next)) != nil else { return nil }
                    return Opening(rest: next, paused: false, meant: false)
                }
            } else if holds.contains(first.folded) {
                rest.removeFirst()
            } else { break }
        }
        return found && !rest.isEmpty ? Opening(rest: rest, paused: true, meant: meant) : nil
    }

    // MARK: What was meant

    private enum Way { case up, down }

    /// The whole fragment is a direction: "pra cima", "um pouco mais pra baixo", "pro topo", "all the way down".
    private static func direction(of words: [Word]) -> Way? {
        let up: Set<String> = ["cima", "topo", "inicio", "comeco", "up", "top"], down: Set<String> = ["baixo", "fim", "final", "down", "bottom"]
        let around: Set<String> = ["pra", "para", "pro", "o", "ate", "la", "so", "mais", "um", "pouco", "pouquinho", "bem", "a", "little", "bit", "lot", "all", "the", "way", "to", "more"]
        let pointing = words.map(\.folded).filter { !around.contains($0) }
        guard pointing.count == 1 else { return nil }
        return up.contains(pointing[0]) ? .up : down.contains(pointing[0]) ? .down : nil
    }

    /// Which way the previous order scrolls, when scrolling is all it does.
    private static func scrolling(_ order: [Word]) -> Way? {
        guard let verb = order.first?.folded, isSingle(order) else { return nil }
        if moves.contains(verb) {
            // "Sobe o volume" and "sobe o arquivo" move no page.
            guard order.dropFirst().allSatisfy({ amounts.contains($0.folded) || pageWords.contains($0.folded) }) else { return nil }
            return verb.hasPrefix("d") ? .down : .up
        }
        guard ["rola", "role", "rolar", "scroll"].contains(verb) else { return nil }
        let up: Set<String> = ["cima", "topo", "inicio", "comeco", "up", "top"]
        return order.contains { up.contains($0.folded) } ? .up : .down
    }

    /// One or more whole orders, each one starting with a verb from the list.
    private static func isOrder(_ words: [Word], after before: [Word]) -> Bool {
        guard let verb = words.first?.folded, orders.contains(verb), let last = words.last, !dangling.contains(last.folded) else { return false }
        if moves.contains(verb) {
            // "Sobe o arquivo" uploads. "Sobe mais" needs a page already moving: after "aumenta o volume" it could be either.
            let about = words.dropFirst().map(\.folded).filter { !amounts.contains($0) }
            return about.isEmpty ? scrolling(before) != nil : about.allSatisfy { pageWords.contains($0) || levelWords.contains($0) }
        }
        if words.count == 1 { return alone.contains(verb) }
        // "Vai embora", "go for it".
        if ["vai", "va", "go"].contains(verb), !["pra", "para", "pro", "no", "na", "to", "back"].contains(words[1].folded) { return false }
        // "Abre isso", "close it": what it points at may have changed since.
        if let object = words.dropFirst().first(where: { !articles.contains($0.folded) }), pointers.contains(object.folded) { return false }
        for index in words.indices.dropFirst() {
            let joined = joins.contains(words[index - 1].folded), paused = words[index - 1].pause
            guard joined || paused, !joins.contains(words[index].folded) else { continue }
            // "Abre o Brave e o Notas" goes on; "abre o Brave e liga pro Murilo" does not.
            guard orders.contains(words[index].folded) || joined && articles.contains(words[index].folded) else { return false }
        }
        return true
    }

    /// The verb that opens, for a fragment that is only a name.
    private static func named(_ words: [Word], meant: Bool, after before: [Word]) -> String? {
        guard let verb = before.first?.folded, ["abre", "abra", "abrir", "open", "launch"].contains(verb), before.count > 1, isSingle(before),
              let first = words.first, words.dropLast().allSatisfy({ !$0.pause }) else { return nil }
        let hasArticle = articles.contains(first.folded)
        guard hasArticle || meant else { return nil }
        let name = hasArticle ? Array(words.dropFirst()) : words
        guard !name.isEmpty, name.count <= 3, name.allSatisfy({ !notNames.contains($0.folded) && !pointers.contains($0.folded) && !orders.contains($0.folded) }),
              name[0].folded.contains(where: { $0.isLetter }) else { return nil }
        // "O telefone tocou" has the shape of a name. Past one word, or without an article, the recognizer's capitals tell them apart.
        guard (hasArticle && name.count == 1) || name.allSatisfy({ $0.isCapitalized }) else { return nil }
        return verb
    }

    private static func isSingle(_ order: [Word]) -> Bool {
        order.dropLast().allSatisfy { !$0.pause } && order.allSatisfy { !joins.contains($0.folded) }
    }

    // MARK: Vocabulary, all folded

    private static let meaning: [[String]] = [
        ["eu", "quis", "dizer"], ["quis", "dizer"], ["eu", "queria", "dizer"], ["queria", "dizer"], ["quer", "dizer"], ["quero", "dizer"], ["digo"],
        ["i", "meant"], ["i", "mean"],
    ]
    private static let turning: [[String]] = [["na", "verdade"], ["ou", "melhor"], ["corrigindo"], ["correcao"], ["actually"], ["or", "rather"], ["make", "that"]]
    private static let denials: Set<String> = ["nao", "no", "nope", "errado", "wrong"]
    private static let holds: Set<String> = ["opa", "ops", "oops", "espera", "pera", "wait", "sorry", "desculpa", "errei", "alias"]
    private static let courtesy: [[String]] = [["por", "favor"], ["por", "gentileza"], ["please"], ["pra", "mim"], ["para", "mim"], ["for", "me"], ["agora"], ["now"]]

    /// The only verbs a correction may start with. Closing an app still lets it ask about unsaved work.
    private static let orders: Set<String> = [
        "abre", "abra", "abrir", "open", "launch", "mostra", "mostre", "mostrar", "show", "entra", "entre", "entrar",
        "fecha", "feche", "fechar", "close", "quit",
        "rola", "role", "rolar", "scroll", "desce", "desca", "descer", "sobe", "suba", "subir", "volta", "volte", "voltar", "vai", "va", "go",
        "aumenta", "aumente", "aumentar", "abaixa", "abaixe", "abaixar", "diminui", "diminua", "diminuir", "increase", "decrease", "raise", "lower",
        "muta", "mute", "pausa", "pause", "pausar", "toca", "toque", "tocar", "play",
        "pesquisa", "pesquise", "pesquisar", "procura", "procure", "procurar", "busca", "busque", "buscar", "search", "find",
    ]
    private static let alone: Set<String> = ["rola", "role", "rolar", "scroll", "volta", "volte", "voltar", "muta", "mute", "pausa", "pause", "pausar", "toca", "play"]
    private static let moves: Set<String> = ["sobe", "suba", "subir", "desce", "desca", "descer"]
    private static let amounts: Set<String> = ["a", "o", "um", "pouco", "pouquinho", "mais", "bem", "muito", "bastante", "tudo", "so", "la", "ate", "pra", "para", "pro"]
    private static let pageWords: Set<String> = ["pagina", "tela", "topo", "inicio", "comeco", "fim", "final", "cima", "baixo"]
    private static let levelWords: Set<String> = ["volume", "som", "brilho"]

    private static let joins: Set<String> = ["e", "and", "depois", "then"]
    private static let articles: Set<String> = ["o", "a", "os", "as", "the"]
    private static let dangling: Set<String> = articles.union(joins).union(["um", "uma", "an", "de", "do", "da", "no", "na", "em", "pra", "para", "pro", "com", "por", "to", "in", "on", "with", "of", "for"])
    private static let pointers: Set<String> = ["isso", "isto", "esse", "essa", "esses", "essas", "este", "esta", "aquele", "aquela", "aquilo", "ele", "ela", "outro", "outra",
                                                "it", "that", "this", "those", "these", "other", "another"]
    private static let notNames: Set<String> = ["que", "gente", "mesmo", "mesma", "contrario", "cara", "tempo", "nada", "hoje", "amanha", "ontem", "obrigado", "obrigada",
                                                "same", "opposite", "one", "nothing", "today", "tomorrow", "yesterday", "thanks", "thank", "you", "e", "and"]

    /// An order under way with one of these may still be taking the words of the message.
    private static let dictating: Set<String> = [
        "escreve", "escreva", "escrever", "digita", "digite", "digitar", "dita", "dite", "ditar", "anota", "anote", "anotar", "grava", "grave", "gravar",
        "manda", "mande", "mandar", "envia", "envie", "enviar", "encaminha", "encaminhe", "encaminhar", "responde", "responda", "responder", "avisa", "avise", "avisar",
        "diz", "diga", "dizer", "fala", "fale", "falar", "comenta", "comente", "comentar", "posta", "poste", "postar", "publica", "publique", "publicar",
        "write", "type", "dictate", "record", "send", "forward", "reply", "answer", "tell", "say", "text", "post", "publish",
    ]
    /// Anywhere in what was said, any of these gives nil: a refusal, a choice, a story, or something that cannot be taken back.
    private static let doubtful: Set<String> = dictating.union([
        "nao", "nunca", "jamais", "nem", "nada", "not", "don't", "dont", "never", "nothing", "cancela", "cancelar", "cancel", "stop",
        "ou", "or", "que", "porque", "because", "se", "if", "ne", "sera",
        "clica", "clique", "clicar", "aperta", "aperte", "apertar", "pressiona", "apaga", "apague", "apagar", "deleta", "delete", "deletar", "exclui", "exclua", "excluir", "remove", "remova", "remover",
        "compra", "compre", "comprar", "paga", "pague", "pagar", "transfere", "transferir", "confirma", "confirme", "confirmar", "assina", "assinar", "instala", "instalar", "desinstala", "esvazia",
        "liga", "ligue", "ligar", "desliga", "desligar", "reinicia", "reiniciar",
        "click", "press", "tap", "erase", "empty", "buy", "purchase", "pay", "transfer", "confirm", "submit", "sign", "install", "uninstall", "call", "restart",
    ])
}
