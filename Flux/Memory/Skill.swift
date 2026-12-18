import Foundation

/// Something Flux knows how to do, written as steps anyone can read and edit:
///
///     ### mudar a resolução (do vídeo) para {número}
///     - also: colocar em {número} (p)
///     - press "Settings|Configurações"
///     - press "Quality*|Qualidade*"
///     - press "{número}p*"
///
/// Words in parentheses may be left out. `{número}` takes a number and `{texto}` takes words. `|` separates other names for the
/// same control and `*` stands for the rest of one. The file says where it applies: in an app, on a site, or anywhere ("Mac").
struct Skill: Equatable {
    struct Place: Equatable {
        var apps: [String] = []
        var sites: [String] = []
        var isAnywhere: Bool { apps.isEmpty && sites.isEmpty }
    }

    var place = Place()
    let title: String
    /// Learned from something Flux worked out, and not written by a person. It is dropped when it stops working.
    var isLearned = false
    private(set) var phrases: [String]
    var steps: [String]

    /// Parse the grammar once when a skill is loaded, not on every spoken request.
    private struct Pattern: Equatable {
        let parts: [Words.Part]
        let weight: Int

        init(_ phrase: String) {
            parts = Words.pattern(phrase)
            weight = parts.filter { if case .word(_, false, _) = $0 { true } else { false } }.count
        }
    }
    private var patterns: [Pattern]

    init(place: Place = .init(), title: String, isLearned: Bool = false, phrases: [String] = [], steps: [String]) {
        self.place = place
        self.title = title
        self.isLearned = isLearned
        self.phrases = phrases
        self.steps = steps
        patterns = ([title] + phrases).map(Pattern.init)
    }

    mutating func addPhrases(_ names: [String]) {
        phrases += names
        patterns += names.map(Pattern.init)
    }

    struct Match: Equatable {
        var skill: Skill
        var value: String
        /// The steps with what was said filled in.
        var steps: [SkillStep] { skill.steps.compactMap { SkillStep($0, value: value) } }
        /// How many words of the skill were said; the more, the surer.
        var weight = 0
    }

    /// The skill this request asks for. Every word said has to belong to the skill, in its order: "vai em favoritos" is not
    /// "favoritar", and "apaga a tela de login do site" is not "apagar a tela". Earlier skills win between equals.
    static func find(_ request: String, in skills: [Skill]) -> Match? {
        let said = Words.spoken(request)
        guard !said.isEmpty else { return nil }
        var best: Match?
        for skill in skills {
            for pattern in skill.patterns {
                guard pattern.weight > best?.weight ?? 0, let value = Words.fit(said[...], pattern.parts[...], in: request) else { continue }
                best = Match(skill: skill, value: value, weight: pattern.weight)
            }
        }
        return best
    }
}

/// One step of a skill, with the other ways to do it when the first is not possible.
enum SkillStep: Equatable {
    enum Which { case first, last, best }
    case press([String], Which)
    /// Presses a switch only when it is not already that way.
    case turn([String], on: Bool)
    case doubleClick([String])
    case menu([[String]])
    case keys(String)
    case type(String)
    case wait(Double)
    case openApp(String)
    case system(String, String)
    indirect case either(SkillStep, SkillStep)

    /// `value` takes the place of `{…}`. Nil when the line is not a step, so a skill with a typing mistake is left out whole.
    init?(_ line: String, value: String) {
        if let cut = line.range(of: " else ") {
            guard let first = SkillStep(String(line[..<cut.lowerBound]), value: value), let second = SkillStep(String(line[cut.upperBound...]), value: value) else { return nil }
            self = .either(first, second)
            return
        }
        let verb = String(line.prefix { $0 != " " })
        var rest = line.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
        let filling = verb == "open_url"
            ? value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? "" : value
        rest = rest.replacingOccurrences(of: #"\{[^}]+\}"#, with: NSRegularExpression.escapedTemplate(for: filling), options: .regularExpression)
        if rest.count >= 2, rest.hasPrefix("\""), rest.hasSuffix("\"") { rest = String(rest.dropFirst().dropLast()) }
        guard !rest.isEmpty else { return nil }
        func names(_ text: String) -> [String] { text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        switch verb {
        case "press": self = .press(names(rest), .first)
        case "turn_on": self = .turn(names(rest), on: true)
        case "turn_off": self = .turn(names(rest), on: false)
        case "press_last": self = .press(names(rest), .last)
        case "press_best": self = .press(names(rest), .best)
        case "double_click": self = .doubleClick(names(rest))
        case "menu":
            let path = rest.components(separatedBy: " > ").map(names)
            guard path.count >= 2, !path.contains(where: \.isEmpty) else { return nil }
            self = .menu(path)
        case "press_keys": self = .keys(rest)
        // What a learned recipe keeps in place of private text cannot be repeated.
        case "type_text": guard !rest.hasPrefix("with the requested text") else { return nil }; self = .type(rest)
        case "wait": guard let seconds = Double(rest) else { return nil }; self = .wait(min(seconds, 10))
        case "open_app": self = .openApp(rest)
        case "open_url": self = .system("link", rest)
        case "open_folder": self = .system("folder", rest)
        case "open_settings": self = .system("settings", rest)
        case "system":
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            self = .system(parts[0], parts.count > 1 ? parts[1] : "")
        default: return nil
        }
    }

    /// Whether a control's name is the one a step asks for. A shortcut in parentheses, as in "Mute (m)", does not count,
    /// and numbers are compared as numbers, so "1.5" is "1,5" and "2" is "2,0".
    static func fits(_ label: String, _ wanted: String) -> Bool {
        let open = wanted.hasSuffix("*")
        let wanted = plain(open ? String(wanted.dropLast()) : wanted)
        guard !wanted.isEmpty else { return false }
        // A control may carry its name and then a description; only the name counts. In "Qualidade Automático (720p60) – 720p60" the 720p
        // is what is chosen now, not a way to choose it.
        return [label, label.components(separatedBy: " – ")[0]].map(plain).contains { name in
            if name == wanted || open && name.hasPrefix(wanted) { return true }
            if let a = Double(name.replacingOccurrences(of: ",", with: ".")), let b = Double(wanted.replacingOccurrences(of: ",", with: ".")) { return a == b }
            return false
        }
    }

    private static func plain(_ text: String) -> String {
        AppIndex.fold(text).replacingOccurrences(of: #"\s*\([^)]*\)$|\s*(…|\.\.\.)$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
}

/// Compares what was said with how a skill is named. Portuguese verbs are written in the infinitive in a skill and come in any
/// form: "muda", "mude" and "mudar" are the same.
enum Words {
    enum Part: Equatable {
        /// `definite` is "o e-mail" as opposed to "um e-mail": sending the one is not writing another.
        case word(String, optional: Bool, definite: Bool = false)
        case number
        case text
    }

    struct Said: Equatable {
        let word: String
        let range: Range<String.Index>
        var indefinite = false
    }

    private static let filler: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "de", "do", "da", "dos", "das", "em", "no", "na", "nos", "nas", "para", "pra", "pro", "por", "com", "e", "ai", "la", "aqui", "agora", "flux",
        "favor", "me", "meu", "minha", "meus", "minhas", "mim", "esse", "essa", "este", "esta", "isso", "ate", "ao", "voce", "pode", "quero", "the", "to", "of", "in", "on", "my", "please", "this", "at",
    ]

    /// Verbs used for the same thing. The first of each is the one skills are written with.
    private static let groups: [[String]] = [
        ["mudar", "trocar", "colocar", "botar", "deixar", "ajustar", "alterar", "definir", "selecionar", "escolher"],
        ["ligar", "ativar", "habilitar"],
        ["desligar", "desativar", "desabilitar", "tirar"],
        ["abrir", "mostrar", "exibir", "ver", "entrar", "acessar"],
        ["procurar", "buscar", "pesquisar", "achar", "encontrar"],
        ["aumentar", "subir", "levantar"],
        ["diminuir", "abaixar", "baixar", "reduzir"],
        ["apagar", "excluir", "deletar", "remover"],
        ["pausar", "parar"],
        ["criar", "fazer"],
        ["mandar", "enviar"],
        ["confirmar", "aceitar"],
        ["pular", "passar"],
    ]
    private static let irregular: [String: [String]] = [
        "abrir": ["vai", "va", "ir", "vamos"], "ver": ["ve", "veja"], "mudar": ["poe", "ponha", "por"], "subir": ["sobe", "suba"], "procurar": ["ache"], "criar": ["faz", "faca"],
        "pausar": ["para", "pare"], "dormir": ["dorme", "durma"], "sair": ["sai", "saia"], "concluir": ["conclui", "conclua"], "transferir": ["transfere", "transfira"], "repetir": ["repete", "repita"], "reduzir": ["reduz"], "diminuir": ["diminui"], "excluir": ["exclui", "exclua"],
    ]
    private static let formsOf: [String: Set<String>] = {
        var all: [String: Set<String>] = [:]
        for group in groups {
            let forms = group.reduce(into: Set<String>()) { $0.formUnion(conjugated($1)); $0.formUnion(irregular[$1] ?? []) }
            for verb in group { all[verb] = forms }
        }
        for (verb, forms) in irregular where all[verb] == nil { all[verb] = conjugated(verb).union(forms) }
        return all
    }()

    private static func conjugated(_ verb: String) -> Set<String> {
        let stem = String(verb.dropLast(2))
        switch verb.suffix(2) {
        case "ar":
            let soft = stem.hasSuffix("c") ? stem.dropLast() + "qu" : stem.hasSuffix("g") ? stem + "u" : stem[...]
            // "Renomear" goes "renomeia".
            if stem.hasSuffix("e") { return [verb, stem + "ia", stem + "ie", stem + "ando"] }
            return [verb, stem + "a", soft + "e", stem + "ando", soft + "em"]
        case "er", "ir": return [verb, stem + "e", stem + "a", stem + "endo", stem + "indo"]
        default: return [verb]
        }
    }

    static func spoken(_ text: String) -> [Said] {
        let all = pieces(text)
        return all.enumerated().compactMap { index, piece in
            // "Para a música" opens with a verb; anywhere else "para" only joins words.
            if index == 0, piece.word == "para", all.count > 1 { return piece }
            guard !filler.contains(piece.word) else { return nil }
            var piece = piece
            piece.indefinite = index > 0 && ["um", "uma", "an"].contains(all[index - 1].word)
            return piece
        }
    }

    /// Words that tell how things are instead of asking for a change. They keep their accent, so no skill is ever made of them.
    private static let telling: Set<String> = ["é", "está", "tá", "são", "estão", "foi", "era", "estava", "estou", "is", "was", "are"]

    private static func pieces(_ text: String) -> [Said] {
        text.matches(of: /[Ee][- ]?[Mm]ails?|[Ww]i[- ]?[Ff]i|\d+(?:[.,]\d+)?|\p{L}+/).map { match in
            let written = String(match.0)
            if telling.contains(written.lowercased()) { return Said(word: "=" + written.lowercased(), range: match.range) }
            let word = AppIndex.fold(written)
            return Said(word: word.filter { $0 != "-" && $0 != " " }, range: match.range)
        }
    }

    static func pattern(_ phrase: String) -> [Part] {
        let all = phrase.matches(of: /\{([^}]+)\}|\(([^)]*)\)|[^\s(){}]+/).flatMap { match -> [Part] in
            if let slot = match.1 { return [slot.lowercased().hasPrefix("n") ? .number : .text] }
            let optional = match.2 != nil
            return pieces(String(match.2 ?? match.0)).map(\.word).map { .word($0, optional: optional) }
        }
        // The article itself is not compared, only which kind it is.
        var parts: [Part] = [], article = false
        for part in all {
            guard case .word(let word, let optional, _) = part else { parts.append(part); article = false; continue }
            if !filler.contains(word) { parts.append(.word(word, optional: optional, definite: article)) }
            article = ["o", "a", "os", "as", "the"].contains(word)
        }
        return parts
    }

    /// What fills the slot ("" when there is none), or nil when the words are not those of the pattern.
    static func fit(_ said: ArraySlice<Said>, _ pattern: ArraySlice<Part>, in text: String) -> String? {
        guard let part = pattern.first else { return said.isEmpty ? "" : nil }
        let rest = pattern.dropFirst()
        switch part {
        case .word(let word, let optional, let definite):
            // An optional word that was said is that word, and not the start of what fills the slot: "renomeia o arquivo" names nothing.
            if let first = said.first, same(first.word, word) { return definite && first.indefinite ? nil : fit(said.dropFirst(), rest, in: text) }
            return optional ? fit(said, rest, in: text) : nil
        case .number:
            guard let first = said.first, first.word.first?.isNumber == true, fit(said.dropFirst(), rest, in: text) != nil else { return nil }
            return first.word
        case .text:
            guard let first = said.first else { return nil }
            // As few words as the rest of the pattern allows, taken from the sentence as it was said.
            for end in said.indices where fit(said[(end + 1)...], rest, in: text) != nil {
                return String(text[first.range.lowerBound..<said[end].range.upperBound])
            }
            return nil
        }
    }

    static func same(_ said: String, _ word: String) -> Bool {
        if said == word { return true }
        if let forms = formsOf[word] { return forms.contains(said) }
        if word.count > 3, ["ar", "er", "ir"].contains(String(word.suffix(2))), conjugated(word).contains(said) { return true }
        // One or several: "legenda" and "legendas".
        if said.count > 3, said + "s" == word || word + "s" == said { return true }
        // A name typed with a slip ("ar-consicionado") is still that name.
        return word.count >= 9 && abs(said.count - word.count) <= 1 && slips(Array(said), Array(word)) <= 1
    }

    static func slips(_ a: String, _ b: String) -> Int { slips(Array(a), Array(b)) }

    private static func slips(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count {
                let next = min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                corner = row[j]
                row[j] = next
            }
        }
        return row[b.count]
    }
}

/// The skills that ship with Flux and those in the vault. The user's come first, so theirs win over the same one of Flux.
struct SkillLibrary {
    let folder: URL

    static let builtIn: [Skill] = Bundle.main.url(forResource: "Skills", withExtension: nil).map(read) ?? []

    /// How to work in any app, for the brains that work step by step. A copy in the vault takes its place.
    var guide: String {
        let name = "Computer Use.md"
        let files = [folder.appendingPathComponent(name)] + (Bundle.main.url(forResource: "Skills", withExtension: nil).map { [$0.appendingPathComponent(name)] } ?? [])
        return files.lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first ?? ""
    }

    /// What applies in this window, the closest fit first: the site, then the app, then the whole Mac.
    func fitting(app: String, title: String) -> [Skill] {
        Self.fitting(Self.read(folder) + Self.replayable(in: folder.appendingPathComponent("Learned", isDirectory: true)) + Self.builtIn,
                     app: app, title: title)
    }

    /// Skills Flux learned from its own work. One is replayed only while its request is plain and its method was taught, verified after a
    /// failure, or seen working twice. A negated request, such as "Não cancelar", is never replayed, however often it worked. The file
    /// itself is not changed: the line stays where it is.
    static func replayable(in folder: URL) -> [Skill] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return files.flatMap { file -> [Skill] in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
            let allowed = Set(AppSkill.parse(text, app: "").recipes.filter(\.replayable).map(\.request))
            return parse(text).filter { allowed.contains($0.title) }
        }
    }

    static func fitting(_ skills: [Skill], app: String, title: String) -> [Skill] {
        func names(_ text: String, _ place: String) -> Bool { " \(QuickCommand.normal(text)) ".contains(" \(QuickCommand.normal(place)) ") }
        // Only a browser shows sites: an e-mail about YouTube is not YouTube.
        let browsing = SafetyGate.isBrowser(app)
        let onSite = browsing ? skills.filter { $0.place.sites.contains { names(title.replacingOccurrences(of: "-", with: " "), $0) } } : []
        return onSite + skills.filter { $0.place.apps.contains { names(app, $0) } } + skills.filter(\.place.isAnywhere)
    }

    private static func read(_ folder: URL) -> [Skill] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .flatMap { file in (try? String(contentsOf: file, encoding: .utf8)).map(parse) ?? [] }
    }

    static func parse(_ markdown: String) -> [Skill] {
        var place = Skill.Place()
        var skills: [Skill] = []
        var open = false
        func list(_ line: String, after prefix: String) -> [String] {
            line.dropFirst(prefix.count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        for raw in markdown.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("### ") {
                skills.append(Skill(place: place, title: String(line.dropFirst(4)), steps: []))
                open = true
            } else if line.hasPrefix("<!-- uses:"), open { skills[skills.count - 1].isLearned = true }
            else if line.hasPrefix("## ") { open = false }
            else if line.hasPrefix("# ") {
                let name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                place = name == "Mac" ? .init() : .init(apps: [name])
            }
            else if line.hasPrefix("Apps:") { place = .init(apps: list(line, after: "Apps:")) }
            else if line.hasPrefix("Site:") { place = .init(sites: list(line, after: "Site:")) }
            else if line.hasPrefix("- "), open {
                let item = String(line.dropFirst(2))
                if item.lowercased().hasPrefix("also:") {
                    skills[skills.count - 1].addPhrases(item.dropFirst(5).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) })
                } else { skills[skills.count - 1].steps.append(item) }
            }
        }
        return skills.filter { skill in !skill.steps.isEmpty && skill.steps.allSatisfy { SkillStep($0, value: "1") != nil } }
    }
}
