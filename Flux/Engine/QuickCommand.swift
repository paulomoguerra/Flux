import Foundation

/// Requests simple enough to run without asking any model: "abre o Safari", "rola para baixo", "copia".
/// Only a whole clause in one of these shapes matches. Anything else, "não abre o Safari" included, goes to the brain.
enum QuickCommand: Equatable {
    enum Direction: String { case up, down }
    enum Amount: Equatable { case little, normal, lot, edge }

    /// The name is what was said; the bundle is the installed app it stands for.
    case openApp(name: String, bundleID: String)
    case quitApp(name: String)
    case scroll(Direction, Amount)
    case keys(String)
    case volume(String)
    case press(label: String)
    case searchWeb(String)
    case openSite(String)
    case again
    case littleMore

    /// Safe to start before the sentence is over: undoing it costs nothing.
    var isHarmless: Bool {
        switch self {
        case .openApp, .scroll: true
        default: false
        }
    }

    struct Reading: Equatable {
        var commands: [QuickCommand]
        /// What is left for the brain, or empty when the commands cover the whole request.
        var rest: String
    }

    /// Reads the commands a request starts with. "Abre o Notas e cria uma nota" gives one command and a rest.
    /// `apps` maps a folded app name to its bundle identifier.
    static func read(_ text: String, apps: (String) -> String?) -> Reading {
        let text = corrected(withoutLeadIn(text))
        let clauses = Clauses.orders(text) { parse($0, apps: apps) != nil || parse("abre \($0)", apps: apps) != nil }
        var commands: [QuickCommand] = []
        for clause in clauses {
            if let command = parse(String(clause), apps: apps) {
                commands.append(command)
            } else if let cut = cutAfterCommand(String(clause), apps: apps) {
                // "Abre o Spotify aumenta o volume", in one breath.
                commands.append(cut.command)
                let rest = read(cut.rest, apps: apps)
                commands += rest.commands
                let after = text[clause.endIndex...]
                if !rest.rest.isEmpty { return Reading(commands: commands, rest: (rest.rest + after).trimmingCharacters(in: .whitespaces)) }
            } else if case .openApp? = commands.last, let command = parse("abre \(clause)", apps: apps) {
                // "Abre o Safari e o Notas": the verb carries over.
                commands.append(command)
            } else {
                return Reading(commands: commands, rest: String(text[clause.startIndex...]).trimmingCharacters(in: .whitespaces))
            }
        }
        return Reading(commands: commands, rest: "")
    }

    /// "Abre o Spotify, quer dizer, o WhatsApp": only what was meant is left, with the verb from before when it was not said again.
    private static func corrected(_ text: String) -> String {
        guard let found = text.range(of: #"(?i)[\s,.]+(?:quer dizer|ou melhor|digo)[\s,]+"#, options: .regularExpression), let verb = text.split(separator: " ").first,
              Agent.isOrderVerb(imperative(AppIndex.fold(String(verb)))), !Screen.writing.contains(AppIndex.fold(String(verb))) else { return text }
        let rest = String(text[found.upperBound...])
        return startsAnOrder(rest) ? rest : "\(verb) \(rest)"
    }

    /// A command with another order right behind it and nothing in between.
    private static func cutAfterCommand(_ clause: String, apps: (String) -> String?) -> (command: QuickCommand, rest: String)? {
        let words = clause.split(separator: " ")
        guard words.count >= 4 else { return nil }
        for index in 2..<(words.count - 1) {
            let rest = String(clause[words[index].startIndex...])
            guard Agent.looksLikeAnOrder(rest), let command = parse(String(clause[..<words[index].startIndex]), apps: apps) else { continue }
            return (command, rest)
        }
        return nil
    }

    /// What people say before getting to the order: "tudo bem.", "ô", "mano", "tu pode", "quero que você". It goes only when an order follows,
    /// so "o volume tá alto" and "cara, que dia" stay as they are.
    static func withoutLeadIn(_ text: String) -> String {
        var text = text.replacingOccurrences(of: #"(?i)^\s*(?:(?:flux|tudo bem|beleza|ok|okay|certo|isso(?: a[ií])?|ent[aã]o|bom|t[aá](?: bom)?|legal|boa|massa|top|perfeito|show|pronto|valeu|obrigad[oa]|ótimo|alright|right|thanks|great)\s*[.,!]+\s+)+(?=\S)"#,
                                             with: "", options: .regularExpression)
        let calls = #"(?i)^\s*(?:(?:flux|ô|ó|ei|cara|mano|velho|véi|bicho|gente|olha|a[ií]|ent[aã]o|agora|vai l[aá] e|por favor|por gentileza|please|hey)[\s,]+|(?:tu|você|voce|vc)\s+(?:pode|podia|consegue|poderia)\s+(?:me\s+)?|(?:pode|podia|consegue|dá pra|da pra)\s+(?:me\s+)?|(?:eu\s+)?(?:quero|queria|preciso|gostaria de)\s+(?:que\s+(?:tu|você|voce|vc)\s+)?|não[,.!]+\s+|nao[,.!]+\s+)"#
        while let found = text.range(of: calls, options: .regularExpression) {
            let rest = String(text[found.upperBound...])
            guard startsAnOrder(rest) || rest.range(of: calls, options: .regularExpression) != nil && startsAnOrder(withoutLeadIn(rest)) else { break }
            text = rest
        }
        return text
    }

    private static func startsAnOrder(_ text: String) -> Bool {
        guard let first = normal(text).split(separator: " ").first.map(String.init) else { return false }
        return Agent.isOrderVerb(first) || Agent.isOrderVerb(imperative(first)) || Dictated.read(text) != nil
    }

    /// "Abrir", "abrindo" and "abri" are "abre": the form commands are written in here.
    static func imperative(_ verb: String) -> String {
        if let known = ["abri": "abre", "abriu": "abre", "subir": "sobe", "subindo": "sobe", "descer": "desce", "descendo": "desce", "sair": "sai", "saindo": "sai", "por": "por", "ir": "vai", "indo": "vai", "fazer": "faz", "ver": "ve"][verb] { return known }
        for (ending, vowel) in [("ando", "a"), ("ar", "a"), ("endo", "e"), ("indo", "e"), ("er", "e"), ("ir", "e")] where verb.count > ending.count + 2 && verb.hasSuffix(ending) {
            return verb.dropLast(ending.count) + vowel
        }
        return verb
    }

    /// The clause as it would be written: the verb as an order, and without the "aí", "só" or "lá" that follow it in speech.
    static func plain(_ clause: String) -> String {
        var text = withoutLeadIn(clause).trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: #"(?i)(?:[\s,]+(?:a[ií]|pra mim|para mim|por favor|cara|mano|véi|viu|tá|né|beleza))+[\s.!]*$"#, with: "", options: .regularExpression)
        guard let end = text.firstIndex(of: " ") else { return imperative(AppIndex.fold(text)) }
        let rest = String(text[end...]).replacingOccurrences(of: #"(?i)^(?:\s+(?:a[ií]|l[aá]|logo|agora|s[oó]|pra mim|me))+(?=\s)"#, with: "", options: .regularExpression)
        return imperative(AppIndex.fold(String(text[..<end])).trimmingCharacters(in: .punctuationCharacters)) + rest
    }

    /// One clause, whole.
    static func parse(_ clause: String, apps: (String) -> String?) -> QuickCommand? {
        if let command = exact(clause, apps: apps) { return command }
        let plain = plain(clause)
        return plain == clause ? nil : exact(plain, apps: apps)
    }

    private static func exact(_ clause: String, apps: (String) -> String?) -> QuickCommand? {
        var said = normal(clause)
        guard !said.isEmpty, said.count <= 80 else { return nil }
        if let fixed = phrases[said] { return fixed }
        if let amount = scrollAmount(said) { return amount }
        if said.contains("volume") || said.contains("som"), let level = volumeLevel(SpokenNumber.digits(in: said)) { return .volume(level) }
        // The words to search keep their accents, so they are cut from what was said and not from the folded copy.
        if let query = firstMatch(#"(?i)^\W*(?:por favor,? |flux,? )?(?:pesquisa|pesquise|pesquisar|procura|procure|busca|busque|search|google|look up)\s+(?:no google|na internet|na web|on google|on the web|the web for|google for)\s+(?:por |sobre |for )?(.+?)[.!?]*$"#, clause)?[1] {
            return .searchWeb(query)
        }
        // "Pesquisa receita de pão no Google", "joga no Google previsão do tempo".
        for pattern in [#"(?i)^\W*(?:pesquisa|pesquise|procura|procure|busca|busque|acha|search)\s+(?:por |sobre |for )?(.+?)\s+(?:no google|na internet|na web|on google)[.!?]*$"#,
                        #"(?i)^\W*(?:joga|bota|coloca|p[oõ]e|v[eê])\s+no google\s+(.+?)[.!?]*$"#] {
            if let query = firstMatch(pattern, clause)?[1] { return .searchWeb(query) }
        }
        said = said.replacingOccurrences(of: " ponto ", with: ".")
        if let place = firstMatch(#"^(?:vai (?:para|pra|pro)|va (?:para|pra)|abre|abra|passa (?:para|pra)|troca (?:para|pra)|muda (?:para|pra))(?: a)? (primeira|segunda|terceira|quarta|quinta|sexta|setima|oitava|ultima) (?:aba|guia)$"#, said)?[1],
           let number = ["primeira", "segunda", "terceira", "quarta", "quinta", "sexta", "setima", "oitava", "ultima"].firstIndex(of: place) { return .keys("cmd+\(number + 1)") }
        if let number = firstMatch(#"^(?:vai (?:pra|para)|va (?:pra|para)|muda (?:pra|para)|abre|troca (?:pra|para)|passa (?:pra|para))(?: a)? (?:aba|guia)(?: numero)? (um|uma|dois|duas|tres|quatro|cinco|seis|sete|oito|[1-8])$"#, said)?[1] {
            let keys = ["um": 1, "uma": 1, "dois": 2, "duas": 2, "tres": 3, "quatro": 4, "cinco": 5, "seis": 6, "sete": 7, "oito": 8]
            if let key = Int(number) ?? keys[number] { return .keys("cmd+\(key)") }
        }
        if let site = object(of: said, verbs: openVerbs + ["entra no", "entra em", "entra na", "acessa", "acesse"])?
            .replacingOccurrences(of: #"^site (do |da |de )?"#, with: "", options: .regularExpression),
           site.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|br|org|net|io|dev|ai|app|gov|edu|tv|me|co)(/\S*)?$"#, options: .regularExpression) != nil {
            return .openSite(site)
        }

        // "Entra no site do G1": the address is not known, and a search finds it.
        if let site = firstMatch(#"(?i)^\W*(?:por favor,? |flux,? )?(?:entra|entre|abre|abra|vai|acessa|acesse|go to|open)\s+(?:no |o |pro |to )?(?:the )?site\s+(?:do |da |de |of )?(.+?)[.!?]*$"#, clause)?[1] {
            return .searchWeb(site)
        }
        let shown = firstMatch(#"^(?:coloca|bota|traz|poe|deixa) (?:o |a |os |as )?(.+?) (?:na|pra|para a|em) (?:frente|primeiro plano)$"#, said)?[1]
        if let name = shown ?? object(of: said, verbs: openVerbs + ["entra no", "entra em", "entra na"]) {
            if let bundle = apps(name) ?? apps(name.replacingOccurrences(of: " ", with: "")) { return .openApp(name: name, bundleID: bundle) }
            if let site = sites[name.replacingOccurrences(of: " ", with: "")] { return .openSite(site) }
        }
        if let name = object(of: said, verbs: quitVerbs), apps(name) != nil { return .quitApp(name: name) }
        if let label = object(of: said, verbs: pressVerbs) {
            let label = label.hasPrefix("e ") ? String(label.dropFirst(2)) : label
            let bare = label.replacingOccurrences(of: #"^(bo\w{0,2}ao|link|aba|opcao|button|tab) (de |do |da |the )?"#, with: "", options: .regularExpression)
            // "Clica no terceiro resultado" or "clica nele" needs someone who understands it.
            guard !bare.isEmpty, bare.split(separator: " ").count <= 5, !pointing.contains(where: { " \(bare) ".contains(" \($0) ") }) else { return nil }
            return .press(label: bare)
        }
        return nil
    }

    // MARK: - Reading

    /// Lower case, no accents, no punctuation around words, no politeness.
    static func normal(_ text: String) -> String {
        var said = AppIndex.fold(text)
            .replacingOccurrences(of: #"[.,;:!?…"“”]+(?=\s|$)|["“”]+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var before = ""
        while before != said {
            before = said
            for opening in openings where said.hasPrefix(opening + " ") { said.removeFirst(opening.count + 1) }
            for closing in closings where said.hasSuffix(" " + closing) { said.removeLast(closing.count + 1) }
        }
        return said
    }

    private static let openings = [
        "flux", "ei", "hey", "oi", "ok", "entao", "agora", "e", "por favor", "please", "voce pode", "pode", "da pra", "can you", "could you", "now",
    ]
    private static let closings = ["por favor", "please", "pra mim", "para mim", "for me", "ai", "agora", "now", "flux", "um instante"]

    /// Places people name like apps. An installed app of that name comes first.
    private static let sites = ["youtube": "youtube.com", "instagram": "instagram.com", "insta": "instagram.com", "facebook": "facebook.com", "gmail": "mail.google.com", "twitter": "x.com", "x": "x.com",
                                "linkedin": "linkedin.com", "github": "github.com", "netflix": "netflix.com", "chatgpt": "chatgpt.com", "tiktok": "tiktok.com", "reddit": "reddit.com", "google": "google.com",
                                "googledrive": "drive.google.com", "drive": "drive.google.com", "googlemaps": "maps.google.com", "amazon": "amazon.com.br", "mercadolivre": "mercadolivre.com.br", "ifood": "ifood.com.br",
                                "twitch": "twitch.tv", "globo": "globo.com", "g1": "g1.globo.com", "uol": "uol.com.br", "wikipedia": "pt.wikipedia.org", "primevideo": "primevideo.com", "whatsappweb": "web.whatsapp.com"]

    private static let openVerbs = ["abre", "abra", "abrir", "abrindo", "volta para", "volta pro", "volta pra", "troca pra", "muda pra", "chama", "roda", "vai para", "vai pro", "vai pra", "va para", "troca para", "troca pro", "muda para", "muda pro",
                                    "inicia", "open", "launch", "switch to", "go to"]
    private static let quitVerbs = ["fecha", "feche", "fechar", "encerra", "encerre", "sai do", "sai da", "quit", "close"]
    private static let pressVerbs = ["clica em", "clica no", "clica na", "clique em", "clique no", "clique na", "aperta em", "aperta no", "aperta na", "aperta",
                                     "aperte", "clica", "clique", "clicar em", "clicar no", "clicar na", "clicar", "click on", "click", "press"]
    private static let articles = ["um", "uma", "o aplicativo do", "o aplicativo da", "o app do", "o app da", "aplicativo", "app", "o aplicativo", "a aplicacao", "o app", "o programa", "the app", "the", "o", "a", "os", "as", "meu", "minha", "my"].sorted { $0.count > $1.count }
    private static let pointing = ["aqui", "ali", "la", "ele", "ela", "nele", "nela", "isso", "esse", "essa", "este", "esta", "primeiro", "primeira", "segundo",
                                   "segunda", "terceiro", "terceira", "ultimo", "ultima", "resultado", "here", "there", "it", "this", "that", "first", "second", "last"]

    /// "abre o safari", ["abre"] → "safari"
    private static func object(of said: String, verbs: [String]) -> String? {
        guard let verb = verbs.filter({ said.hasPrefix($0 + " ") }).max(by: { $0.count < $1.count }) else { return nil }
        var rest = String(said.dropFirst(verb.count + 1))
        for article in articles where rest.hasPrefix(article + " ") {
            rest.removeFirst(article.count + 1)
            break
        }
        return rest.isEmpty ? nil : rest
    }

    private static func scrollAmount(_ said: String) -> QuickCommand? {
        // "Vola para baixo" and "bola para cima" are how a soft R comes out of the recognizer; with a direction after it, it is "rola".
        let said = said.replacingOccurrences(of: #"^(?:vola|bola|hola|ola|rolla|roda|rolo) (?=(?:a pagina |a tela )?(?:para |pra )(?:baixo|cima))"#, with: "rola ", options: .regularExpression)
        if let end = firstMatch(#"^(?:vai|va|volta|rola|desce|sobe|go)(?: ate| la)?(?: o| pro| para o| pra| to the| ao)? (?:la )?(final|fim|rodape|topo|comeco|inicio|bottom|top)(?: (?:da|de|of the) (?:pagina|tela|page))?$"#, said)?[1],
           said.contains("pagina") || said.contains("tela") || said.contains("page") || said.hasPrefix("vai") && ["final", "fim", "rodape", "topo"].contains(end) || !said.hasPrefix("volta") && !said.hasPrefix("vai") {
            return .scroll(["final", "fim", "rodape", "bottom"].contains(end) ? .down : .up, .edge)
        }
        if let way = firstMatch(#"^(?:da|de|faz|make)? ?(?:um |uma |a )?(?:scroll|rolada|rolagem)(?: (?:para |pra )?(baixo|cima|up|down))?$"#, said)?[1], said != "scroll" || way.isEmpty {
            return .scroll(way == "cima" || way == "up" ? .up : .down, .normal)
        }
        // Amount first, direction last: "rola um pouquinho pra baixo", "desce bem mais", "scroll all the way up".
        if let match = firstMatch(#"^(rola|role|rolar|desce|desca|sobe|suba|scroll)(?: (?:a |the )?(?:pagina|tela|page))? (um pouco|um pouquinho|so um pouco|so um pouquinho|so mais um pouquinho|so mais um pouco|so mais|mais um pouco|bem mais|bastante|muito|a little|a bit|a lot|all the way)(?: (?:para |pra )?(baixo|cima|up|down))?$"#, said) {
            let verb = match[1], how = match[2], way = match[3]
            let direction: Direction
            if way == "cima" || way == "up" || ["sobe", "suba"].contains(verb) { direction = .up }
            else { direction = .down }
            switch how {
            case "um pouco", "um pouquinho", "so um pouco", "so um pouquinho", "so mais um pouquinho", "so mais um pouco", "so mais", "mais um pouco", "a little", "a bit":
                return .scroll(direction, .little)
            case "bem mais", "bastante", "muito", "a lot": return .scroll(direction, .lot)
            default: return .scroll(direction, .edge)
            }
        }
        let pattern = #"^(?:(?:rola|role|rolar|desce|desca|sobe|suba|scroll)(?: mais)?(?: (?:a |the )?(?:pagina|tela|page))?)(?: (?:para |pra |a )?(baixo|cima|up|down))?(?: (um pouco|um pouquinho|so um pouco|so um pouquinho|mais um pouco|bastante|muito|mais|tudo|ate o fim|ate o final|ate o comeco|ate o topo|ate em cima|ate embaixo|la pro comeco|la pro topo|la pro fim|pro comeco|pro topo|pro fim|pro final|a little|a bit|a lot|more|to the top|to the bottom))?$"#
        guard let match = firstMatch(pattern, said) else { return nil }
        let verb = said.prefix { $0 != " " }
        let way = match[1], how = match[2]
        let direction: Direction
        switch (way, verb) {
        case ("cima", _), ("up", _): direction = .up
        case ("baixo", _), ("down", _): direction = .down
        case (_, "sobe"), (_, "suba"): direction = .up
        case (_, "desce"), (_, "desca"): direction = .down
        default:
            if how.contains("topo") || how.contains("comeco") || how.contains("top") || how.contains("cima") { direction = .up }
            else { direction = .down }
        }
        switch how {
        case "um pouco", "um pouquinho", "so um pouco", "so um pouquinho", "mais um pouco", "a little", "a bit": return .scroll(direction, .little)
        case "bastante", "muito", "a lot": return .scroll(direction, .lot)
        case "", "mais", "more": return .scroll(direction, .normal)
        default: return .scroll(direction, .edge)
        }
    }

    private static func volumeLevel(_ said: String) -> String? {
        if let match = firstMatch(#"^(?:coloca|bota|poe|deixa|muda|mude|change|set)?\s*(?:o |the )?(?:volume|som)(?: (?:em|no|para|pra|to|at))? (\d{1,3})(?: por cento| %|%| percent)?$"#, said),
           let level = Int(match[1]), level <= 100 { return String(level) }
        // "Aumenta o volume pra 80" gives the level; "aumenta em 10" does not.
        if let match = firstMatch(#"^(?:aumenta|sobe|abaixa|baixa|diminui|raise|lower) (?:o |the )?(?:volume|som) (?:para|pra|ate|to) (\d{1,3})(?: por cento|%)?$"#, said), let level = Int(match[1]), level <= 100 { return String(level) }
        if firstMatch(#"^(?:coloca|bota|poe|deixa|aumenta|sobe)? ?(?:o )?(?:volume|som) (?:no|ao|pro|para o) (?:maximo|talo)$"#, said) != nil { return "100" }
        if firstMatch(#"^(?:coloca|bota|poe|deixa|abaixa|baixa)? ?(?:o )?(?:volume|som) (?:no|ao|pro|para o) minimo$"#, said) != nil { return "5" }
        if firstMatch(#"^(?:aumenta|aumente|sobe|levanta|raise|turn up)(?: um pouco| um pouquinho| mais)? (?:o |esse |the )?(?:volume|som)(?: um pouco| um pouquinho| mais)?$"#, said) != nil { return "up" }
        if firstMatch(#"^(?:baixa|abaixa|abaixe|diminui|diminua|lower|turn down)(?: um pouco| um pouquinho| mais)? (?:o |esse |the )?(?:volume|som)(?: um pouco| um pouquinho| mais)?$"#, said) != nil { return "down" }
        return nil
    }

    /// The patterns are fixed strings, so each one is compiled once and kept.
    private static let compiled = NSCache<NSString, NSRegularExpression>()

    private static func firstMatch(_ pattern: String, _ text: String) -> [String]? {
        let key = pattern as NSString
        let made = compiled.object(forKey: key) ?? (try? NSRegularExpression(pattern: pattern)).map { regex in
            compiled.setObject(regex, forKey: key)
            return regex
        }
        guard let regex = made,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static let phrases: [String: QuickCommand] = {
        var table: [String: QuickCommand] = [:]
        func add(_ command: QuickCommand, _ said: String) {
            for phrase in said.split(separator: "|") { table[String(phrase)] = command }
        }
        add(.keys("ctrl+tab"), "proxima aba|aba seguinte|vai para a proxima aba|vai pra proxima aba|passa a aba|next tab")
        add(.keys("ctrl+shift+tab"), "aba anterior|vai para a aba anterior|volta uma aba|volta a aba|previous tab")
        add(.keys("cmd+t"), "nova aba|aba nova|abre uma aba|abre uma nova aba|abre uma aba nova|abre outra aba|new tab|open a new tab")
        add(.keys("cmd+w"), "fecha a aba|fecha essa aba|fecha esta aba|fechar aba|fecha a janela|fecha essa janela|fecha esta janela|close the tab|close tab|close this tab|close the window|close this window")
        add(.keys("cmd+n"), "nova janela|janela nova|abre uma janela|abre uma nova janela|abre uma janela nova|new window|open a new window")
        add(.keys("cmd+["), "volta|voltar|volta uma pagina|volta a pagina|pagina anterior|go back|back")
        add(.keys("cmd+]"), "avanca|avanca uma pagina|proxima pagina|go forward")
        add(.keys("cmd+r"), "recarrega|recarrega a pagina|atualiza a pagina|atualiza|reload|refresh|reload the page")
        add(.keys("cmd+plus"), "aumenta o zoom|mais zoom|da zoom|zoom in|aumenta a letra")
        add(.keys("cmd+minus"), "diminui o zoom|menos zoom|tira o zoom|zoom out|diminui a letra")
        add(.keys("cmd+c"), "copia|copiar|copia isso|copia isto|copy|copy that|copy this")
        add(.keys("cmd+v"), "cola|colar|cola aqui|cola isso|paste|paste it|paste here")
        add(.keys("cmd+x"), "recorta|recorta isso|cut|cut that")
        add(.keys("cmd+z"), "desfaz|desfazer|desfaz isso|desfaca|undo|undo that")
        add(.keys("cmd+shift+z"), "refaz|refazer|refaz isso|redo")
        add(.keys("cmd+a"), "seleciona tudo|selecionar tudo|seleciona todo o texto|select all")
        add(.keys("cmd+s"), "salva|salvar|salva isso|salva o arquivo|save|save it|save this")
        add(.keys("cmd+f"), "busca na pagina|procura na pagina|find on page")
        add(.keys("escape"), "aperta esc|cancela isso|press escape")
        add(.volume("mute"), "muta|muta o som|silencia|silencia o mac|tira o som|desliga o som|mute")
        add(.volume("unmute"), "desmuta|volta o som|liga o som|tira do mudo|unmute")
        add(.keys("ctrl+tab"), "passa para a proxima aba|passa pra proxima aba|troca de aba|muda de aba|outra aba")
        add(.keys("ctrl+shift+tab"), "volta para a aba anterior|volta pra aba anterior|passa pra aba anterior")
        add(.keys("cmd+t"), "abre uma nova guia|nova guia|guia nova|abre uma guia nova|abre um new tab|cria uma aba|abre a nova aba")
        add(.keys("cmd+w"), "fecha aba|fecha a guia|fecha essa guia|fecha janela")
        add(.keys("cmd+["), "volta pra pagina anterior|volta para a pagina anterior|volta para tras|volta pra tras")
        add(.keys("cmd+r"), "da um refresh|da refresh|atualiza essa pagina|da um reload")
        add(.keys("cmd+plus"), "da um zoom|da mais zoom|aumenta a letra um pouco|aumenta um pouco a letra|aumenta um pouco o zoom")
        add(.keys("cmd+0"), "volta o zoom pro normal|volta o zoom para o normal|zoom normal|tira o zoom todo|reseta o zoom")
        add(.keys("cmd+c"), "copia esse texto|copia o texto|copia esse|da um ctrl c|da ctrl c|ctrl c|control c|da um copy")
        add(.keys("cmd+v"), "da um ctrl v|da ctrl v|ctrl v|control v|cola o texto|cola ai")
        add(.keys("cmd+z"), "desfaz a ultima|desfaz a ultima acao|desfaz a ultima coisa|da um ctrl z|ctrl z|control z")
        add(.keys("cmd+s"), "salva esse documento|salva o documento|salva esse arquivo|salva ai")
        add(.keys("return"), "aperta enter|da enter|da um enter|enter|press enter|aperta return|confirma com enter")
        add(.keys("escape"), "aperta escape|da um esc|esc")
        add(.keys("tab"), "aperta tab")
        add(.keys("space"), "aperta espaco|aperta o espaco|aperta a barra de espaco")
        add(.volume("up"), "mais alto|aumenta ai")
        add(.volume("down"), "mais baixo")
        add(.volume("mute"), "deixa no mudo|bota no mudo|coloca no mudo|poe no mudo|no mudo|fica mudo")
        add(.keys("ctrl+shift+tab"), "vai pra guia anterior|vai para a guia anterior|volta pra guia anterior")
        add(.keys("ctrl+tab"), "muda pra proxima guia|muda para a proxima guia|vai pra proxima guia|vai para a proxima guia")
        add(.keys("return"), "pressiona a tecla enter|pressiona enter")
        add(.keys("escape"), "pressiona esc|pressiona escape")
        add(.keys("space"), "press the space bar|pressiona a barra de espaco")
        add(.keys("tab"), "aperta a tecla tab|pressiona a tecla tab")
        add(.again, "de novo|outra vez|repete|faz de novo|mais uma vez|again|do it again|one more time")
        add(.littleMore, "mais um pouco|um pouco mais|mais|so mais um pouco|a little more|a bit more|more")
        return table
    }()
}

/// Cuts a request at "e", "depois", "and then"…
enum Clauses {
    /// Cuts only where the next part can stand as an order of its own, so "Romeu e Julieta" and "Salvar e Sair" stay whole.
    /// After a verb that writes or searches, everything up to the next order is what to write or search.
    static func orders(_ text: String, isCommand: (String) -> Bool) -> [Substring] {
        let pieces = split(text)
        guard var start = pieces.first?.startIndex else { return [] }
        let takesText = ["escreve", "escreva", "digita", "digite", "responde", "responda", "write", "type", "reply"]
        // These take the rest only when they tell someone something: "avisa a Ana que…". "Envia e fecha a janela" is two orders.
        let tells = ["diz", "diga", "fala", "fale", "manda", "mande", "envia", "envie", "avisa", "avise", "send", "tell"]
        var out: [Substring] = []
        for (index, piece) in pieces.enumerated().dropFirst() {
            let before = text[start..<pieces[index - 1].endIndex]
            let verb = QuickCommand.normal(String(before)).split(separator: " ").first.map(String.init) ?? ""
            let next = String(piece)
            // "Rola e clica e anexar": a click with no target is not a complete clause.
            if ["clica", "clique", "aperta", "aperte"].contains(QuickCommand.normal(String(before))),
               text[before.endIndex..<piece.startIndex].trimmingCharacters(in: .whitespaces).lowercased() == "e" { continue }
            let telling = tells.contains(verb) && before.range(of: #"(?i)\s(?:que|that)\s|:|,"#, options: .regularExpression) != nil && Dictated.read(String(before)) != nil
            guard !takesText.contains(verb), !telling || isCommand(next), Agent.looksLikeAnOrder(next) || Negation.refuses(next) || piece.contains("?") || isCommand(next) else { continue }
            out.append(before)
            start = piece.startIndex
        }
        out.append(text[start...])
        return out
    }

    private static let splitter = try? NSRegularExpression(
        pattern: #"(?<=[.!?;])\s+(?=\S)|[,;.]?\s+(?:e\s+depois|e\s+ent[aã]o|e\s+a[ií]|depois|ent[aã]o|and\s+then|then|e|and|mas|but)\s+"#, options: [.caseInsensitive])

    static func split(_ text: String) -> [Substring] {
        guard let regex = splitter else { return [text[...]] }
        var pieces: [Substring] = []
        var start = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let cut = Range(match.range, in: text), cut.lowerBound > start else { continue }
            pieces.append(text[start..<cut.lowerBound])
            start = cut.upperBound
        }
        if start < text.endIndex { pieces.append(text[start...]) }
        return pieces
    }
}

/// "Não abre o Safari" asks for nothing to be done, and no model gets to decide otherwise.
enum Negation {
    private static let refusals: Set<String> = ["nao", "nunca", "jamais", "nem", "dont", "don't", "never"]

    static func refuses(_ text: String) -> Bool {
        guard !text.contains("?") else { return false }
        let words = QuickCommand.normal(text).split(separator: " ").map(String.init)
        if let first = words.first, refusals.contains(first) { return true }
        if words.starts(with: ["do", "not"]) { return true }
        // "Fecha o Spotify não." The last word takes the order back, unless it is something to be written.
        if let last = words.last, refusals.contains(last), words.count > 1, let first = words.first, Agent.isOrderVerb(QuickCommand.imperative(first)), Screen.writing.isDisjoint(with: words.prefix(1)) { return true }
        // "Eu não quero que você feche" refuses too: a no before the first verb that orders.
        guard let no = words.firstIndex(where: refusals.contains), let order = words.firstIndex(where: Agent.isOrderVerb) else { return false }
        return no < order
    }

    /// The words of a request without the ones a "no" takes back: in "escreve para a Ana mas não envia" nobody asks to send.
    static func wanted(in text: String) -> [String] {
        let words = QuickCommand.normal(text).split(separator: " ").map(String.init)
        var kept: [String] = [], skipping = 0
        for word in words {
            if refusals.contains(word) || ["sem", "without"].contains(word) { skipping = 4; continue }
            if skipping > 0 { skipping -= ["e", "mas", "depois", "and", "but", "then"].contains(word) ? skipping : 1; continue }
            kept.append(word)
        }
        return kept
    }

    static func isNo(_ word: String) -> Bool { refusals.contains(word) || ["sem", "without"].contains(word) }

    /// Whether the request rules this control out: "fecha a janela sem salvar" must never press Salvar.
    static func rulesOut(_ label: String, in text: String) -> Bool {
        let words = QuickCommand.normal(text).split(separator: " ").map(String.init)
        let named = QuickCommand.normal(label).split(separator: " ").filter { $0.count > 3 }.map { String($0.prefix(4)) }
        for (index, word) in words.enumerated() where refusals.contains(word) || ["sem", "exceto", "menos", "without", "except"].contains(word) {
            if words[(index + 1)...].prefix(4).contains(where: { next in named.contains { next.hasPrefix($0) } }) { return true }
        }
        return false
    }
}

/// The apps installed on this Mac, by the names people use for them.
final class AppIndex: @unchecked Sendable {
    static let shared = AppIndex()
    private let lock = NSLock()
    private var byName: [String: String] = [:]
    private var shownByBundle: [String: String] = [:]
    private(set) var names: [String] = []

    /// Other names people say for apps that ship with macOS or are common.
    private static let aliases: [String: String] = [
        "calculadora": "com.apple.calculator", "notas": "com.apple.Notes", "bloco de notas": "com.apple.Notes", "mensagens": "com.apple.MobileSMS",
        "e-mail": "com.apple.mail", "email": "com.apple.mail", "correio": "com.apple.mail", "calendario": "com.apple.iCal", "agenda": "com.apple.iCal",
        "lembretes": "com.apple.reminders", "fotos": "com.apple.Photos", "musica": "com.apple.Music", "mapas": "com.apple.Maps",
        "ajustes": "com.apple.systempreferences", "ajustes do sistema": "com.apple.systempreferences", "configuracoes": "com.apple.systempreferences",
        "preferencias": "com.apple.systempreferences", "settings": "com.apple.systempreferences", "system settings": "com.apple.systempreferences",
        "terminal": "com.apple.Terminal", "finder": "com.apple.finder", "chrome": "com.google.Chrome", "t3 code": "com.t3tools.t3code", "t3 contos": "com.t3tools.t3code", "te te we code": "com.t3tools.t3code", "open bot": "app.openbot.desktop", "vs code": "com.microsoft.VSCode",
        "code": "com.microsoft.VSCode", "brave": "com.brave.Browser", "whats app": "net.whatsapp.WhatsApp", "edge": "com.microsoft.edgemac", "word": "com.microsoft.Word", "excel": "com.microsoft.Excel", "zap": "net.whatsapp.WhatsApp", "whats": "net.whatsapp.WhatsApp", "whatsapp": "net.whatsapp.WhatsApp",
        "zapzap": "net.whatsapp.WhatsApp", "monitor de atividade": "com.apple.ActivityMonitor", "loja de aplicativos": "com.apple.AppStore",
        "pre-visualizacao": "com.apple.Preview", "editor de texto": "com.apple.TextEdit",
    ]

    static func fold(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0.value != 0x200E }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
    }

    /// Names for the recognizer to expect, so "abre o Figma" is not written "abre o figo".
    var hints: [String] {
        let frequent = ["Flux", "T3 Code", "OpenBot", "Brave", "WhatsApp", "YouTube", "rola para cima", "rola para baixo",
                        "scroll down", "scroll up", "clica em", "clica no vídeo", "próxima aba", "abre a conversa"]
        return frequent + lock.withLock { names.filter { !frequent.contains($0) }.prefix(100 - frequent.count) }
    }

    func refresh() {
        let home = NSHomeDirectory()
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "\(home)/Applications", "/System/Library/CoreServices"]
        var found: [String: String] = [:]
        var shown: [String] = []
        var byBundle: [String: String] = [:]
        for folder in folders {
            for entry in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where entry.hasSuffix(".app") {
                let path = "\(folder)/\(entry)"
                if folder.hasSuffix("CoreServices"), entry != "Finder.app" { continue }
                guard let bundle = Bundle(path: path)?.bundleIdentifier else { continue }
                let display = Self.localName(path) ?? FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
                for name in [display, String(entry.dropLast(4))] where found[Self.fold(name)] == nil { found[Self.fold(name)] = bundle }
                shown.append(display)
                byBundle[bundle.lowercased()] = display
            }
        }
        let installed = Set(found.values.map { $0.lowercased() })
        for (alias, bundle) in Self.aliases where found[alias] == nil && installed.contains(bundle.lowercased()) { found[alias] = bundle }
        lock.withLock {
            byName = found
            names = shown
            shownByBundle = byBundle
        }
    }

    /// The name in the user's language. macOS gives it only to programs translated into that language, and Flux is not.
    private static func localName(_ path: String) -> String? {
        guard let language = Locale.preferredLanguages.first, let table = NSDictionary(contentsOfFile: "\(path)/Contents/Resources/InfoPlist.loctable") as? [String: Any] else { return nil }
        let tag = language.replacingOccurrences(of: "-", with: "_")
        guard let names = (table[tag] ?? table[String(tag.prefix(2))]) as? [String: Any] else { return nil }
        return (names["CFBundleDisplayName"] ?? names["CFBundleName"]) as? String
    }

    /// Only names already present in the utterance are offered as possible launch targets.
    func candidates(in text: String) -> [String] {
        let words = " " + Self.fold(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        return lock.withLock {
            Array(byName.keys.filter { $0.count >= 3 && words.contains(" " + $0 + " ") }
                .sorted { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }.prefix(6))
        }
    }

    func displayName(for bundleID: String) -> String? { lock.withLock { shownByBundle[bundleID.lowercased()] } }

    /// The bundle an app name stands for, only when it is exactly one installed app's name.
    func bundleID(for name: String) -> String? {
        lock.withLock {
            let wanted = Self.fold(name)
            return byName[wanted] ?? Self.closest(to: wanted, in: Array(byName.keys)).flatMap { byName[$0] }
        }
    }

    /// A name one letter off ("Spotfy"), when only one installed app is that close. Short names are too alike for this.
    static func closest(to name: String, in names: [String]) -> String? {
        guard name.count >= 6 else { return nil }
        let close = names.filter { abs($0.count - name.count) <= 1 && $0.first == name.first && Words.slips($0, name) == 1 }
        return close.count == 1 ? close[0] : nil
    }
}
