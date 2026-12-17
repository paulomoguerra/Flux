import Foundation

/// "E coloca o título em negrito", said while a brain is still at work: part of the same job, not the next one.
enum Addition {
    private static let joins: Set<String> = ["e", "ah", "tambem", "mas", "inclusive", "alias", "ou", "and", "also", "but", "plus", "oh"]
    /// What something being made is told, rather than a new thing to open or play.
    private static let edits: Set<String> = [
        "coloca", "coloque", "poe", "ponha", "bota", "adiciona", "adicione", "acrescenta", "acrescente", "inclui", "inclua", "tira", "tire", "remove", "remova",
        "troca", "troque", "muda", "mude", "usa", "use", "deixa", "deixe", "capricha", "lembra", "lembre",
        "add", "include", "put", "make", "change", "keep", "leave",
    ]
    private static let manners: Set<String> = ["em", "com", "sem", "so", "na", "no", "para", "pra", "in", "with", "without", "only"]

    /// Anything else waits its turn, as every order always did, so being unsure never loses one.
    static func belongs(_ text: String) -> Bool {
        let said = QuickCommand.normal(QuickCommand.withoutLeadIn(text))
        let words = said.split(separator: " ").map(String.init)
        // "Às 16h", "amanhã", "na sexta de manhã": a time on its own is about what is being made.
        if words.count < 7, !text.contains("?"), said.range(of: #"^(?:e |and )?(?:(?:as|pras|para as|a partir das|das|at) (?:\d|uma|duas|tres|quatro|cinco|seis|sete|oito|nove|dez|onze|doze|vinte|meio|meia)|(?:ao )?meio[ -]?dia|(?:(?:na|no|pra|para|on) )?(?:hoje|amanha|today|tomorrow|segunda|terca|quarta|quinta|sexta|sabado|domingo|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b)"#, options: .regularExpression) != nil,
           !words.contains(where: { Agent.isOrderVerb($0) }) { return true }
        guard words.count > 1, !text.contains("?"), !HandsFree.isStop(text), OnDemandRequest.named(in: text) == nil else { return false }
        // "E depois abre o Safari" is for afterwards, and the queue already does that.
        if said.range(of: #"^(?:e |and )?(?:depois|quando|assim que|then|after|when)\b"#, options: .regularExpression) != nil { return false }
        if joins.contains(words[0]) || Negation.isNo(words[0]) { return true }
        let reading = QuickCommand.read(text) { AppIndex.shared.bundleID(for: $0) }
        if reading.rest.isEmpty, !reading.commands.isEmpty { return false }
        return edits.contains(words[0]) || manners.contains(words[0])
    }

    /// "Quanto falta?", "qual é a capital da Austrália?": something to answer on the side. With an order anywhere in it ("pode abrir o
    /// Safari?", "resume isso e manda pro João") it waits its turn instead, because a side question is never carried out.
    static func isQuestion(_ text: String) -> Bool {
        let words = QuickCommand.normal(text).split(separator: " ").map(String.init)
        let asking: Set<String> = ["qual", "quais", "quanto", "quanta", "quantos", "quantas", "quem", "quando", "onde", "como", "porque", "por", "o", "que", "sera",
                                   "what", "which", "who", "when", "where", "how", "why", "is", "are"]
        guard let first = words.first, text.contains("?") || asking.contains(first) && SystemBrain.obviousRoute(text) == .question else { return false }
        return !words.contains { Agent.isOrderVerb(QuickCommand.imperative($0)) } && OnDemandRequest.named(in: text) == nil
    }

    /// "Não envia ainda", "sem mandar": nothing that cannot be undone may go out on the strength of the first order.
    static func takesBack(_ text: String) -> Bool {
        let words = Set(QuickCommand.normal(text).split(separator: " ").map(String.init))
        return words.subtracting(Negation.wanted(in: text)).contains { SafetyGate.isWeightyWord($0) }
    }
}
