import Foundation

/// What kind of thing was said, told by its form alone, for the models that cannot tell. A small one takes "semana que vem eu preciso enviar
/// o relatório" for an order and presses Enviar, so nothing goes to it as an order unless it has the form of one.
/// Being unsure costs an answer in words. Silence on a real order is the worst mistake here, so an order anywhere in the talk wins.
enum Utterance: Equatable {
    /// Thinking aloud, telling a story, repeating someone else's words, talking to someone in the room.
    case talk
    case question
    /// The order, with its politeness turned into a plain order: "consegue tocar no Anexar aí?" is "toca no Anexar". Otherwise as it was said,
    /// to the letter, because it may hold a message.
    case order(String)
    /// None of those for sure.
    case unsure

    private static let others: Set<String> = ["amor", "filho", "filha", "filhinho", "filhinha", "mae", "pai", "vo", "vovo", "querido", "querida", "bebe", "meninos", "meninas", "criancas"]
    private static let exclamations: Set<String> = ["caraca", "nossa", "caramba", "putz", "eita", "vixe", "aff", "poxa", "credo", "uau", "ufa", "droga", "puts", "opa", "wow", "damn"]
    private static let asking: Set<String> = ["qual", "quais", "quanto", "quanta", "quantos", "quantas", "quem", "quando", "onde", "aonde", "cade", "como", "porque", "sera",
                                              "what", "which", "who", "when", "where", "how", "why"]
    /// These open a question as often as an order: "vai chover hoje?", "entre os dois, qual é melhor?".
    private static let either: Set<String> = ["vai", "va", "vao", "entre", "entra", "volta", "para", "passa", "conta", "toca", "roda", "liga", "joga", "cria", "marca", "muda", "baixa", "sobe", "desce", "google", "play", "open", "start", "set", "turn", "go"]

    static func read(_ text: String) -> Utterance {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let said = QuickCommand.normal(text)
        let words = said.split(separator: " ").map(String.init)
        guard let first = words.first else { return .unsure }
        let asks = text.hasSuffix("?")

        if matches(said, #"^(?:ola|oi|e ai|bom dia|boa tarde|boa noite|hi|hello|tudo bem|tudo bom)(?:[, ]+(?:flux|tudo bem|tudo bom|como vai|beleza))*$"#) { return .question }
        if others.contains(first), words.count > 2 { return .talk }
        // "Eu quero que você abra…" speaks to Flux, whatever comes after it.
        if let order = wish(text) { return .order(order) }
        if asking.contains(first) || said.hasPrefix("o que ") || said.hasPrefix("por que ") { return .question }

        if !asks, reports(said) { return laterOrder(in: text, after: #"[,.;!]\s+"#).map(Utterance.order) ?? .talk }
        if exclamations.contains(first) || matches(said, #"^(?:ha){2,}|^k{3,}"#) {
            let rest = String(text.drop { !$0.isWhitespace }).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!…"))
            if !rest.isEmpty, case .order(let order) = read(rest) { return .order(order) }
            if let order = laterOrder(in: rest, after: #"[,.;!]\s+"#) { return .order(order) }
            return rest.hasSuffix("?") ? .question : .talk
        }
        if !asks, narrates(said), !startsAfterTime(said) {
            return laterOrder(in: text, after: #"[,.;!:]\s+|\s+(?:ent[aã]o|por isso|a[ií]|so|then)\s+"#).map(Utterance.order) ?? .talk
        }
        if let order = order(in: text, asks: asks) { return .order(order) }
        return asks ? .question : .unsure
    }

    /// Whether a model may be asked to choose something to press for this.
    static func mayAct(_ clause: String) async -> Bool {
        switch read(clause) {
        case .order: true
        case .unsure: await SystemBrain.route(clause) == .order
        case .talk, .question: false
        }
    }

    /// A question with an order behind it: "que horas são? Abre o Spotify."
    static func hasOrderAfterQuestion(_ text: String) -> Bool {
        guard let mark = text.firstIndex(of: "?") else { return false }
        let rest = text[text.index(after: mark)...].trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty, case .order = read(rest) { return true }
        return false
    }

    // MARK: - Talk

    /// Someone else's words: "a Ana falou pra eu clicar…", "no vídeo ele diz: abre o navegador".
    private static func reports(_ said: String) -> Bool {
        let tells = #"(?:falou|disse|pediu|mandou|diz|dizia|falava|contou|perguntou|respondeu|achou|acha|comentou|sugeriu|said|says|told|asked)"#
        return matches(said, #"^(?:no|na|nesse|nessa|naquele|naquela|in the|in that) (?:video|filme|jogo|livro|texto|tutorial|podcast|aula|reuniao|movie|book|meeting)\b.*\b(?:diz|dizia|fala|falava|falou|disse|said|says)\b"#)
            || matches(said, #"^(?:ele|ela|eles|elas|he|she|they|(?:o|a|os|as|meu|minha|the|my) (?!que\b)[a-z]+(?: [a-z]+)?) (?:me |ja |so |tambem )*"# + tells + #"\b"#)
    }

    private static let times = #"(?:(?:ai )?(?:ontem|anteontem|hoje cedo|outro dia|(?:semana|mes|ano) passad[oa]|(?:semana|mes|ano) que vem|amanha|mais tarde|depois|yesterday|tomorrow|next week|last week|later))"#

    /// The user's own doings and plans: "ontem eu cliquei", "acho que depois eu anexo", "vou almoçar".
    private static func narrates(_ said: String) -> Bool {
        [
            #"^(?:eu )?(?:acho|achei|pensei|imagino|lembrei|sonhei|espero|duvido|i think|i guess|maybe) (?:que |eu )?"#,
            #"^(?:eu abri|(?:eu )?(?:vou|fui|ia|tava|estava|estou|to|tive|fiz|cliquei|apertei|mandei|enviei|perdi|esqueci|apaguei|fechei|nem|quase|devia|deveria|precisava|comecei|terminei|i was|i went|i'll|i am|i'm)) "#,
            #"^(?:nao e que|ainda bem|que bom|que pena|que raiva|talvez|it's so)\b"#,
            "^" + times + #"\b.*\b(?:eu|a gente|i|we)\b"#,
            #"^(?:eu|a gente)\b.*\b(?:ontem|anteontem|(?:semana|mes|ano) passad[oa]|(?:semana|mes|ano) que vem|amanha|mais tarde)\b"#,
        ].contains { matches(said, $0) }
    }

    /// "Depois manda pra Ana que eu cheguei": right after the time comes the order.
    private static func startsAfterTime(_ said: String) -> Bool {
        guard let time = said.range(of: "^" + times + #"[, ]+"#, options: .regularExpression), let verb = said[time.upperBound...].split(separator: " ").first.map(String.init) else { return false }
        return Agent.isOrderVerb(verb) && !verb.hasSuffix("r")
    }

    /// The order that comes after a story, to the letter: "tô com fome, abre o iFood".
    private static func laterOrder(in text: String, after separator: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: separator, options: .caseInsensitive) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let cut = Range(match.range, in: text) else { continue }
            // What follows "ele disse:" is still his.
            if text[..<cut.lowerBound].contains(":"), reports(QuickCommand.normal(text)) { return nil }
            let rest = String(text[cut.upperBound...]), said = QuickCommand.normal(rest)
            guard !reports(said), !narrates(said) || startsAfterTime(said) else { continue }
            if let order = wish(rest) ?? order(in: rest, asks: rest.hasSuffix("?")) { return order }
        }
        return nil
    }

    // MARK: - Orders

    private static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    private static func cut(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<max(1, match.numberOfRanges)).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static let wanting = #"^(?:flux[,\s]+)?(?:eu\s+)?(?:preciso|quero|queria|gostaria(?:\s+de)?|i\s+(?:want|need))\s+"#

    /// A wish addressed to Flux, as an order: "queria que você escrevesse…", "preciso que o título fique Orçamento".
    private static func wish(_ text: String) -> String? {
        if let found = cut(text, wanting + #"que\s+(?:o|a)\s+(?:campo\s+)?(.+?)\s+(?:fique|seja|vire|mude\s+para|ficasse|fosse)\s+(.+?)[.!]*$"#) { return "troca \(found[0]) por \(found[1])" }
        if let found = cut(text, wanting + #"que\s+(?:(?:voc[eê]|vc|tu|flux)\s+)?(?:me\s+)?(\S+)(.*)$"#) {
            let verb = command(AppIndex.fold(found[0]))
            if Agent.isOrderVerb(verb) { return verb + found[1] }
        }
        return nil
    }

    /// The order in what was said, or nil when it does not begin as one.
    private static func order(in text: String, asks: Bool) -> String? {
        if let found = cut(text, #"^(?:flux[,\s]+)?me\s+(?:leva|leve|joga)\s+(?:l[aá]\s+)?(?:n[oa]s?|em|pr[oa]s?|para\s+(?:o|a|os|as)|at[eé]\s+(?:o|a)?)\s+(.+?)(?:\s+(?:a[ií]|l[aá]))?[ ?.!]*$"#) { return "vai para \(found[0])" }
        // "Consegue tocar no Anexar aí?": the politeness goes, and so does the question mark it brought.
        if let found = cut(text, #"^(?:flux[,\s]+)?(?:(?:boa|ok|t[aá]|certo|beleza)[,.!]?\s+)?(?:ser[aá]\s+que\s+)?(?:(?:voc[eê]|vc|tu|c[eê])\s+)?(?:consegue|pode|poderia|podia|d[aá]\s+(?:pra|para)|tem\s+como|can\s+you|could\s+you|would\s+you)\s+(?:(?:voc[eê]|vc|tu)\s+)?(?:me\s+|por\s+favor\s+|please\s+)?(\S+)(.*)$"#) {
            let verb = command(AppIndex.fold(found[0]))
            let whole = verb + found[1]
            guard Agent.isOrderVerb(verb) || Dictated.read(whole) != nil else { return nil }
            // A message keeps every word, also the last ones.
            if Dictated.read(whole) != nil { return found[1].contains(":") ? whole : whole.replacingOccurrences(of: #"\s*\?+$"#, with: "", options: .regularExpression) }
            return whole.replacingOccurrences(of: #"(?i)(?:[\s,]+(?:a[ií]|pra mim|para mim|por favor|please|n[eé]|t[aá]))*[\s?.!]*$"#, with: "", options: .regularExpression)
        }
        if matches(text, #"(?i)^(?:flux[,\s]+)?d[aá] (?:um |uma )?(?:play|pause|pausa|zoom|enter|refresh|reload|like|copy|paste)\b"#) { return text }
        let plain = QuickCommand.withoutLeadIn(text)
        guard let first = QuickCommand.normal(plain).split(separator: " ").first.map(String.init) else { return nil }
        // "Vai chover amanhã" is about the weather; "vai procurar a nota" is an order.
        if let next = cut(QuickCommand.normal(plain), #"^(?:vai|v[aã]o)\s+(\w+[aei]r)\b"#)?.first, !Agent.isOrderVerb(command(next)) { return nil }
        // A question mark at the end of "abre o Safari?" is only the tone of voice. After "vai chover hoje?" it is not.
        if asks { return Agent.isOrderVerb(first) && !either.contains(first) && !first.hasSuffix("r") ? text : nil }
        return Agent.isOrderVerb(first) || Agent.isOrderVerb(QuickCommand.imperative(first)) || Dictated.read(text) != nil || SystemBrain.startsWithAnOrder(plain) ? text : nil
    }

    /// "Escrevesse", "clicar", "abrindo": the form orders are written in.
    private static func command(_ verb: String) -> String {
        for (ending, vowel) in [("asse", "a"), ("esse", "e"), ("isse", "e")] where verb.hasSuffix(ending) && verb.count > ending.count + 1 { return verb.dropLast(ending.count) + vowel }
        return Agent.isOrderVerb(verb) && !verb.hasSuffix("r") ? verb : QuickCommand.imperative(verb)
    }
}

/// What was said asks for nothing: the turn ends without a word.
struct NothingAsked: Error {}
