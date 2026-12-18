import Foundation

/// Text rules for the task record: how requests are read, and what may be kept or shown to a brain. Pure, so it can be tested alone.
enum AgentText {
    /// The marker a failed reply carries in Flux's own words. The same text Mind writes; kept here so this file stands alone.
    static let failedMarker = "[[FAILED]]"

    /// Words that carry no topic: "pesquisa sobre o relatório" is about the report, not about "sobre".
    static let stopWords: Set<String> = [
        "a", "o", "as", "os", "um", "uma", "uns", "umas", "de", "do", "da", "dos", "das", "em", "no", "na", "nos", "nas", "por", "para",
        "pra", "com", "e", "ou", "que", "se", "eu", "voce", "vc", "me", "meu", "minha", "seu", "sua", "isso", "isto", "esse", "essa",
        "este", "esta", "ele", "ela", "ao", "aos", "the", "an", "of", "to", "in", "on", "for", "and", "or", "is", "it", "me", "my", "your",
        "you", "that", "this", "with", "about", "sobre", "agora", "por", "favor", "please", "can", "could", "pode", "fala", "flux",
        // Generic words of the task record itself: "pesquisa sobre X" is not about another "pesquisa".
        "tarefa", "tarefas", "task", "tasks", "pesquisa", "pesquise", "pesquisar", "research", "pergunta", "pergunte", "ask", "faz", "faca", "fazer",
        // Question words: "qual é a capital?" and "qual o triplo?" share no topic just because both start with "qual".
        "qual", "quais", "quem", "onde", "quando", "quanto", "quanta", "quantos", "quantas", "como", "porque", "sao", "responda",
        "responde", "resposta", "nome", "so",
        // Verbs that every request has: "abre o Mail" is not about "abre o relatório".
        "abre", "abra", "abrir", "procura", "procure", "procurar", "exporta", "exporte", "exportar", "cria", "crie", "criar", "manda", "mande",
        "mandar", "envia", "envie", "enviar", "mostra", "mostre", "mostrar", "volta", "volte", "voltar", "fecha", "feche", "fechar", "liga",
        "ligue", "ligar", "desliga", "muda", "mude", "mudar", "diz", "open", "find", "search", "create", "send", "show", "close", "export", "go", "back",
    ]

    /// Verbs that open an order to Flux: "abre o Safari", "escreve outro relatório". An order is never the answer to a question Flux waits
    /// for, however short; an answer such as "é abril, só me diga o título" does not open with one of these.
    static let orderVerbs: Set<String> = [
        "abre", "abra", "abrir", "fecha", "feche", "fechar", "escreve", "escreva", "escrever", "cria", "crie", "criar", "envia", "envie",
        "enviar", "manda", "mande", "mandar", "rola", "role", "rolar", "toca", "toque", "tocar", "pausa", "pause", "procura", "procure",
        "procurar", "pesquisa", "pesquise", "mostra", "mostre", "mostrar", "liga", "ligue", "ligar", "desliga", "desligue", "muda", "mude",
        "mudar", "exporta", "exporte", "exportar", "salva", "salve", "salvar", "apaga", "apague", "apagar", "imprime", "imprima", "planeja",
        "planeje", "copia", "copie", "cola", "cole", "move", "mova", "clica", "clique", "digita", "digite", "anota", "anote",
    ]

    static func opensWithOrderVerb(_ request: String) -> Bool {
        guard let first = normal(request).split(separator: " ").first else { return false }
        return orderVerbs.contains(String(first))
    }

    /// Wording that says the person starts another task on purpose. Only this overrides a question Flux is waiting to have answered.
    static let newTaskCues = ["nova tarefa", "outra tarefa", "novo pedido", "outro pedido", "new task", "another task", "new request"]

    static func startsNewTask(_ request: String) -> Bool {
        let said = normal(request)
        return newTaskCues.contains { said.contains($0) }
    }

    /// Words that send a request back to a topic it names: "volta para o relatório".
    static let returnWords: Set<String> = ["volta", "volte", "voltar", "retorna", "retorne", "return", "back"]

    /// Words that point back to what was just discussed: "isso", "de novo", "again".
    static let followUpWords: Set<String> = [
        "isso", "isto", "esse", "essa", "este", "esta", "ele", "ela", "aquilo", "mesmo", "mesma", "tambem", "outra", "outro", "novamente",
        "it", "that", "this", "again", "also", "same", "more",
    ]

    /// Folded: no accents, no case, no punctuation, single spaces. "Ei, Flux: Continua!" → "continua".
    static func normal(_ text: String) -> String {
        var folded = fold(text)
        for opening in ["ei", "oi", "ok", "hey"] where folded.hasPrefix(opening + " ") {
            folded.removeFirst(opening.count + 1)
        }
        if folded.hasPrefix("flux ") { folded.removeFirst(5) }
        if folded.hasSuffix(" flux") { folded.removeLast(5) }
        return folded.split(separator: " ").joined(separator: " ")
    }

    static func fold(_ text: String) -> String {
        // "what's" is one word, so the apostrophe goes rather than turning into a space.
        let unquoted = text.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        let plain = unquoted.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let spaced = String(plain.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return spaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Words of two letters or more, folded.
    static func words(_ text: String) -> Set<String> {
        Set(normal(text).split(separator: " ").map(String.init).filter { $0.count >= 2 })
    }

    static func contentWords(_ text: String) -> Set<String> {
        words(text).subtracting(stopWords)
    }

    /// Words that show a secret or a code. Anything with one of them is kept as a marker, never as text.
    static func isSensitive(_ text: String) -> Bool {
        let folded = " " + fold(text) + " "
        let markers = [" senha", " password", " passcode", " passwd", " token", " api key", " chave de api", " cvv", " codigo de verificacao",
                       " codigo de seguranca", " verification code", " private key", " chave privada", " cartao de credito", " credit card",
                       " card number", " numero do cartao", " pin "]
        return markers.contains { folded.contains($0) }
    }

    /// What may be kept of a text: no secrets, e-mails, links, long numbers, or the marker that Flux writes for a failed step.
    static func clean(_ text: String, limit: Int) -> String {
        // Links go first: a token in a link's query is part of the link, not a secret in the sentence.
        var value = text.replacingOccurrences(of: failedMarker, with: "")
        value = value.replacingOccurrences(of: #"https?://\S+"#, with: "[link]", options: .regularExpression)
        if isSensitive(value) { return "[omitido]" }
        value = value.replacingOccurrences(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, with: "[e-mail]", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?:\d[\s.\-]?){7,}\d"#, with: "[número]", options: .regularExpression)
        value = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clip(value, limit: limit)
    }

    /// Shorter than `limit` characters, with an ellipsis when cut. Never cuts inside a character.
    static func clip(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(max(0, limit - 1))) + "…"
    }

    /// The app a task is about, as far as it is kept: a short name, nothing about the window.
    static func target(_ app: String?) -> String? {
        guard let app, !app.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return clean(app, limit: 60)
    }

    /// The question at the end of a reply, when the reply ends with one. Nil for a statement.
    static func question(in reply: String) -> String? {
        let trimmed = reply.replacingOccurrences(of: failedMarker, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("?") else { return nil }
        let sentence = trimmed.split(whereSeparator: { ".!\n".contains($0) }).last.map(String.init) ?? trimmed
        let kept = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? trimmed : kept
    }

    private static let correctionOpenings = [
        "nao era", "nao e ", "nao foi", "nao eh", "nao quis", "nao quero", "nao, era", "errado", "era ", "eu quis dizer", "quis dizer",
        "i meant", "no i meant", "not that", "thats wrong", "that is wrong", "wrong", "no it was", "no that was",
    ]

    /// "Não, era 15 horas", "errado", "I meant the other one": the user puts a value or a step right.
    static func isCorrection(_ request: String) -> Bool {
        let said = normal(request)
        return correctionOpenings.contains { said == $0.trimmingCharacters(in: .whitespaces) || said.hasPrefix($0) }
    }
}
