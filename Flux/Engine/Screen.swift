import Foundation

/// What the window in front offers: its controls, numbered as cua-driver numbers them, and its text.
struct Screen: Equatable {
    struct Control: Equatable {
        let row: Int
        let role: String
        let label: String
        var value = ""
        /// Where it is, in screen points from the top left. Nil when the app does not say.
        var frame: CGRect?
        var isEnabled = true
        /// For a switch, whether it is on. Nil for anything else.
        var isOn: Bool?
        /// The name is a text found inside and not the control's own, so it may be anything, a message included.
        var isNamedInside = false
        var automationID = ""

        var isField: Bool { TreeParser.fields.contains(role) }
        /// How the control is listed for the brain, which picks one of these lines and nothing else.
        var line: String { "\(row) \(role) \(label.isEmpty ? "(no name)" : String(label.prefix(60)))" }
    }

    var app = ""
    var title = ""
    /// Session-only fingerprint of the active T3 document, never written to memory or sent to a model.
    var documentID: Int?
    /// Where that document is, for T3 Code only, under the same rule.
    var address: String?
    var controls: [Control] = []
    var texts: [String] = []
    /// The rows that are selected, which is all that changes when one is clicked in a list.
    var selected: [Int] = []
    var headings: [String] = []
    var voiceNotes: [VoiceNote] = []

    /// Controls worth offering for a request: those sharing a word with it first, then the rest in order, up to `limit`.
    func offered(for request: String, limit: Int = 60) -> [Control] {
        let controls = controls.filter(\.isEnabled)
        guard controls.count > limit else { return controls }
        let wanted = Self.words(request)
        let close = controls.filter { !Self.words($0.label).isDisjoint(with: wanted) }.prefix(limit)
        let rows = Set(close.map(\.row))
        return (close + controls.filter { !rows.contains($0.row) }.prefix(limit - close.count)).sorted { $0.row < $1.row }
    }

    /// Never reuse a model's row number after reading a new snapshot. Require an unambiguous
    /// match, or the exact same bounds when several controls share a label.
    func refreshed(_ old: Control) -> Control? {
        let matches = controls.filter {
            $0.isEnabled && $0.role == old.role && $0.label == old.label && $0.isNamedInside == old.isNamedInside
        }
        if matches.count == 1, !old.label.isEmpty { return matches.first }
        guard let bounds = old.frame else { return nil }
        let placed = matches.filter { $0.frame == bounds && $0.value == old.value }
        return placed.count == 1 ? placed.first : nil
    }

    /// The control with exactly this name.
    func exactly(_ name: String) -> Control? {
        let wanted = QuickCommand.normal(name)
        return wanted.isEmpty ? nil : Self.same(controls.filter { $0.isEnabled && QuickCommand.normal(Self.title($0)) == wanted || $0.isEnabled && QuickCommand.normal($0.label) == wanted })
    }

    /// For a model that named a control nobody has: how many have the name, and which names come close.
    func clue(about name: String) -> String {
        let wanted = QuickCommand.normal(name), words = wanted.split(separator: " ").filter { $0.count > 2 }.map { String($0.prefix(5)) }
        let named = controls.filter { QuickCommand.normal($0.label) == wanted || QuickCommand.normal(Self.title($0)) == wanted }
        if named.count > 1 { return "\(named.count) controls are called “\(name)”: find shows each with what is around it." }
        if let one = named.first, !one.isEnabled { return "“\(one.label)” is there and is dimmed, so it cannot be pressed now." }
        let near = controls.filter { control in control.isEnabled && words.contains { QuickCommand.normal(control.label).contains($0) } }.map(\.label)
        let shown = Array(NSOrderedSet(array: near).compactMap { $0 as? String }.prefix(8))
        return shown.isEmpty ? "No name comes close to “\(name)”." : "Names that come close: " + shown.map { "“\($0.prefix(60))”" }.joined(separator: ", ") + "."
    }

    /// The single control with this name, read as a person would: accents, case and a trailing "button" do not matter.
    /// Nil when none or several match, because a guess between two is not an obvious press.
    func control(named name: String) -> Control? {
        let wanted = QuickCommand.normal(name)
        guard !wanted.isEmpty else { return nil }
        let exact = controls.filter { QuickCommand.normal($0.label) == wanted && $0.isEnabled }
        if let one = Self.same(exact) { return one }
        guard exact.isEmpty else { return nil }
        let whole = controls.filter { $0.isEnabled && " \(QuickCommand.normal($0.label)) ".contains(" \(wanted) ") }
        return whole.count == 1 && wanted.count >= 4 ? whole[0] : nil
    }

    /// "Escreve bom dia na mensagem": the words to write and the field named last, when exactly one field has that name.
    /// "Apaga o que tá em Cidade e escreve Belém", "troca o nome por Ana", "limpa o campo Busca": the field and all it should hold then.
    /// Nil unless exactly one field has that name, so the request goes on to be read another way.
    /// `rest` is the next order, when there is one: "troca o nome por Ana e clica em Salvar".
    func replacing(in request: String) -> (field: Control, text: String, rest: String)? {
        let inside = #"(?:(?:tudo|o texto|o conte[uú]do|o que (?:(?:t[aá]|est[aá]|tem|tiver|estiver)(?: escrito)?))\s+)?(?:(?:no|na|em|do|da|de|o|a)\s+)?(?:campo\s+(?:de\s+|do\s+|da\s+)?)?"#
        let patterns = [
            #"(?i)^\W*(?:flux\W+)?(?:apagar?|apague|limpar?|limpe|tirar?|tire|remover?|remova|deletar?|delete|esvaziar?|esvazie)\s+"# + inside + #"(.+?)\s*(?:,|\s+e)\s+(?:depois\s+)?(?:escrever?|escreva|colocar?|coloque|botar?|p[oôõ][er]|digitar?|digite)\s+(.+?)(?:\s+(?:no lugar|em vez disso))?[.!]*$"#,
            #"(?i)^\W*(?:flux\W+)?(?:trocar?|troque|substituir?|substitua|mudar?|mude|alterar?|altere)\s+"# + inside + #"(.+?)\s+(?:por|para|pra)\s+(.+?)[.!]*$"#,
            #"(?i)^\W*(?:flux\W+)?(?:clear|erase|empty)\s+(?:the\s+)?(.+?)(?:\s+field)?\s+and\s+(?:write|type|put)\s+(.+?)[.!]*$"#,
            #"(?i)^\W*(?:flux\W+)?(?:replace|change)\s+(?:the\s+)?(.+?)(?:\s+field)?\s+(?:with|to)\s+(.+?)[.!]*$"#,
            #"(?i)^\W*(?:flux\W+)?(?:limpar?|limpe|esvaziar?|esvazie|clear|empty)\s+(?:the\s+)?"# + inside + #"(.+?)(?:\s+field)?[.!]*$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)),
                  let name = Range(match.range(at: 1), in: request) else { continue }
            // An order after the text or after the name of the field is not part of it.
            func parts(_ range: Range<String.Index>) -> (String, String) {
                let whole = request[range], pieces = Clauses.split(String(whole))
                for piece in pieces.dropFirst() where piece.split(separator: " ").count >= 2 && Agent.looksLikeAnOrder(String(piece)) {
                    let before = pieces.prefix { $0.startIndex < piece.startIndex }
                    return (String(piece.base[..<before.last!.endIndex]), String(piece.base[piece.startIndex...]))
                }
                return (String(whole), "")
            }
            let hasText = match.numberOfRanges > 2
            let (label, afterName) = hasText ? (String(request[name]), "") : parts(name)
            let (words, afterText) = hasText ? Range(match.range(at: 2), in: request).map(parts) ?? ("", "") : ("", "")
            let wanted = QuickCommand.normal(label)
            let fields = controls.filter { $0.isField && $0.role != "SecureTextField" && QuickCommand.normal($0.label) == wanted }
            guard fields.count == 1 else { continue }
            return (fields[0], words.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ")), hasText ? afterText : afterName)
        }
        return nil
    }

    func writing(in request: String) -> (field: Control, text: String)? {
        let pattern = #"(?i)^\W*(?:flux\W+)?(?:escreve|escreva|digita|digite|coloca|coloque|bota|p[oõ]e|write|type|put)\s+(.+)\s+(?:no|na|em|in the|in|on the)\s+(?:campo\s+(?:de\s+|do\s+|da\s+)?)?([^,;:]+?)[.!]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)),
              let words = Range(match.range(at: 1), in: request), let name = Range(match.range(at: 2), in: request) else { return nil }
        let wanted = QuickCommand.normal(String(request[name]))
        let fields = controls.filter { $0.isField && QuickCommand.normal($0.label) == wanted }
        let text = request[words].trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' "))
        return fields.count == 1 && !text.isEmpty ? (fields[0], text) : nil
    }

    static let writing: Set<String> = [
        "escreve", "escreva", "digita", "digite", "responde", "responda", "coloca", "coloque", "bota", "poe", "pesquisa", "pesquise", "procura", "procure", "busca", "busque",
        "preenche", "preencha", "escrever", "digitar", "responder", "colocar", "pesquisar", "procurar", "buscar", "preencher", "anota", "anote", "adiciona", "adicione", "acrescenta", "acrescente",
        "insere", "insira", "cria", "crie", "manda", "mande", "envia", "envie", "diz", "diga", "avisa", "avise", "pergunta", "pergunte", "send", "tell", "ask", "add", "write", "type", "reply", "search", "put", "fill", "find",
    ]

    private static let reaching: Set<String> = [
        "vai", "va", "abre", "abra", "entra", "entre", "mostra", "mostre", "clica", "clique", "aperta", "aperte", "seleciona", "selecione", "escolhe", "escolha", "marca", "marque",
        "troca", "muda", "volta", "go", "open", "show", "click", "press", "select", "choose", "pick", "switch",
    ]

    /// The one pressable control whose whole name the request says: "vai para o Bluetooth". Not when the request has text to write
    /// or more than one part, where a name may be there for another reason.
    func mentioned(in request: String) -> Control? {
        let normalized = QuickCommand.normal(request)
        let said = " \(normalized) "
        // The request has to be about going there or pressing it. In "renomeia Projeto para Cliente" the names mean something else.
        guard let verb = normalized.split(separator: " ").first, Self.reaching.contains(String(verb)), !Negation.refuses(request) else { return nil }
        guard Clauses.split(request).count == 1, Set(said.split(separator: " ").map(String.init)).isDisjoint(with: Self.writing) else { return nil }
        let named = controls.filter { control in
            let label = QuickCommand.normal(control.label)
            return !control.isField && control.isEnabled && label.count >= 4 && said.contains(" \(label) ") && !Negation.rulesOut(control.label, in: request)
        }
        let longest = named.map { $0.label.count }.max() ?? 0
        let best = named.filter { $0.label.count == longest }
        return Self.same(best)
    }

    /// The control whose name is the request itself, in any form of the verb: "envia" is the button Enviar.
    func called(_ request: String) -> Control? {
        let said = Words.spoken(request)
        guard !said.isEmpty, said.count <= 6 else { return nil }
        return Self.same(controls.filter {
            guard !$0.isField, $0.isEnabled, !$0.label.isEmpty, !$0.label.contains("{") else { return false }
            return Words.fit(said[...], Words.pattern($0.label)[...], in: request) != nil
        })
    }

    /// The one control among these. A row and the button inside it with the same name are one thing, and the inner one is pressed.
    private static func same(_ controls: [Control]) -> Control? {
        guard let last = controls.last else { return nil }
        if controls.count == 1 { return last }
        guard let inner = last.frame, controls.allSatisfy({ $0.frame.map { $0.insetBy(dx: -2, dy: -2).contains(inner) } ?? false }) else { return nil }
        return last
    }

    static func words(_ text: String) -> Set<String> {
        Set(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
    }

    /// What can be read on the window, for answering a question about it.
    var readable: String {
        let fields = controls.filter { !$0.value.isEmpty }.map { "\($0.label.isEmpty ? $0.role : $0.label): \($0.value.prefix(300))" }
        let names = controls.filter { $0.value.isEmpty && !$0.label.isEmpty }.map(\.label)
        return ["Window “\(title)” of \(app)", (texts + fields).prefix(40).joined(separator: "\n"),
                names.isEmpty ? "" : "Controls: " + names.prefix(40).joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
