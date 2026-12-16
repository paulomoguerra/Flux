import Foundation

/// Writing to someone, read from how people say it: "escreve pra ela que vou fazer o Pix", "manda bom dia pro Murilo", "responde que sim".
struct Dictated: Equatable {
    /// The person named, or nil for whoever the open conversation is with.
    var to: String?
    var text: String
    /// "Manda" and "responde" send; "escreve" only writes, unless "e envia" comes after.
    var sends: Bool

    /// "… e envia" at the end. The "e" or a pause has to be there: in "ele pode mandar" and "é ela quem manda" nobody asks to send.
    private static let sendAfter = #"(?i)(?:\s+e\s+|\s*[,.;]+\s*(?:e\s+)?)(?:depois\s+|já\s+|pode\s+)?(?:(?:clica|aperta)(?:\s+(?:em|no|na))?(?:\s+bot[aã]o(?:\s+de)?)?\s+enviar|envia|envie|manda|mande|send(?: it)?)(?:\s+(?:pra|para)\s+(?:ele|ela))?\s*[.!]*$"#
    private static let pronouns: Set<String> = ["ele", "ela", "eles", "elas", "him", "her", "them"]
    /// Who cannot be written to, and words that show the "name" is really part of the sentence: "manda pra Ana o que eu pedi".
    private static let nobody: Set<String> = ["mim", "nos", "gente", "me", "voce", "todos", "todo", "mundo", "us", "o", "a", "os", "as", "tudo", "isso", "aquilo", "ingles", "portugues", "lixo", "lixeira", "cima", "baixo"]
    /// What is sent as a thing and not as words: "manda fotos pra ela".
    private static let things: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "uns", "umas", "esse", "essa", "esses", "essas", "este", "esta", "isso", "isto", "aquele", "aquela", "meu", "minha", "tudo", "mais", "outra", "outro",
        "mensagem", "mensagens", "email", "emails", "foto", "fotos", "imagem", "imagens", "video", "videos", "audio", "audios", "arquivo", "arquivos", "documento", "documentos", "localizacao", "figurinha", "figurinhas",
        "sticker", "stickers", "gif", "gifs", "contato", "link", "links", "pix", "dinheiro", "convite", "print", "comprovante", "relatorio",
    ]

    /// The sentence without its "… e envia", and whether it had one.
    static func withoutSending(_ said: String) -> (text: String, sends: Bool) {
        guard let tail = said.range(of: sendAfter, options: .regularExpression), tail.lowerBound > said.startIndex else { return (said, false) }
        return (said.replacingCharacters(in: tail, with: ""), true)
    }

    private static let writingVerbs: Set<String> = ["escreve", "escreva", "escrever", "digita", "digite", "write"]
    private static let toPronoun = #"(?:\s+(?:uma |a )?(?:mensagem(?: de resposta)?|resposta))?\s+(?:pra|para|pro|ao|à|to)\s+(?:ele|ela|eles|elas|him|her|them)\b"#

    /// "Escreve pra ela uma mensagem de parabéns" asks for a text to be made up, and "no WhatsApp …" says where. Neither is the text.
    private static func describesText(_ body: String) -> Bool {
        AppIndex.fold(body).contains(/^(?:(?:(?:um|uma|o|a|outro|outra|algum|alguma|qualquer|meu|minha|esse|essa|este|esta) )?(?:mensagem|texto|textinho|resumo|poema|resposta|e-?mail|recado|bilhete|convite|carta|agradecimento|coisa|elogio|pergunta|message|text|summary|poem|reply|note)\b|o que\b|o seguinte\b|the following\b|algo\b|(?:assim|isso|isso aqui|this)[ .:]*$|sobre\b|about\b|de\b|em (?:ingles|portugues|espanhol|frances)\b|in (?:english|portuguese)\b|(?:no|na|nesse|nessa|neste|nesta|pelo|pela|via|on) (?:app|aplicativo|whats|zap|telegram|messenger|mensagens|slack|discord|signal|teams|instagram|campo|chat|conversa|grupo|privado)|(?:perguntando|dizendo|falando|avisando|pedindo|agradecendo|explicando|contando|convidando|confirmando|cobrando|lembrando|desejando|asking|saying|telling)\b)|\be (?:clica|aperta)\b/)
    }

    static func inCurrentChat(_ request: String) -> Bool {
        QuickCommand.normal(request).contains(/^(?:nesse grupo|neste grupo|nessa conversa|nesta conversa|nesse chat|neste chat|aqui|in this (?:chat|group))\b|^(?:responda|responde|escreve|escreva|manda|envia|reply|write|send) (?:nesse grupo|neste grupo|nessa conversa|nesta conversa|nesse chat|neste chat|aqui|in this (?:group|chat))\b/)
    }

    static func isReply(_ request: String) -> Bool {
        QuickCommand.normal(request).contains(/^(?:respond[ae]|responder|reply|(?:escrev[ae]|digite|digita) (?:uma |a )?(?:mensagem de )?resposta)\b/)
    }

    /// Compare only capitalization and punctuation added at the very end. Keep numbers, internal
    /// punctuation, accents and negations intact. Delivery always uses the original dictated words.
    static func sameBody(_ a: String, _ b: String) -> Bool {
        func normalized(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: #"[.!?…]+\s*$"#, with: "", options: .regularExpression)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return !normalized(a).isEmpty && normalized(a) == normalized(b)
    }

    static func read(_ said: String) -> Dictated? {
        if let question = ChatContext.question(said) { return question }
        var said = said.replacingOccurrences(of: #"(?i)^\W*(?:flux\W+)?(?:agora\s+)?(?:pode\s+)?"#, with: "", options: .regularExpression)
        let here = inCurrentChat(said)
        let place = #"(?:nesse grupo|neste grupo|nessa conversa|nesta conversa|nesse chat|neste chat|aqui|in this (?:group|chat))"#
        if here {
            said = said.replacingOccurrences(of: "(?i)^" + place + #"[,:\s]+"#, with: "", options: .regularExpression)
            said = said.replacingOccurrences(of: #"(?i)^(\w+)\s+"# + place + #"[,:\s]+"#, with: "$1, ", options: .regularExpression)
        }
        let sends: Bool
        (said, sends) = withoutSending(said)
        func match(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: "(?i)^" + pattern + #"\s*$"#), let found = regex.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)) else { return nil }
            return (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: said).map { String(said[$0]) } ?? "" }
        }
        func built(_ verb: String, _ to: String?, _ text: String) -> Dictated? {
            let text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”,:"))
            guard !text.isEmpty else { return nil }
            let onlyWrites = writingVerbs.contains(verb.lowercased())
            let name = to?.trimmingCharacters(in: .whitespaces)
            if let name, !Set(AppIndex.fold(name).split(separator: " ").map(String.init)).isDisjoint(with: nobody) { return nil }
            return Dictated(to: name.flatMap { pronouns.contains(AppIndex.fold($0)) ? nil : $0 }, text: text.prefix(1).uppercased() + text.dropFirst(), sends: sends || !onlyWrites)
        }
        let verb = #"(escreve|escreva|escrever|digita|digite|manda|mande|mandar|envia|envie|enviar|responde|responda|responder|fala|fale|diz|diga|avisa|avise|avisar|falar|dizer|write|send|tell|reply)"#
        let person = #"(?:pra|para|pro|ao|à|to)\s+(?:a\s+|o\s+)?"#
        let name = #"([\p{L}’' .-]{2,40}?)"#
        let saying = #"\s*(?:,|:|\s(?:dizendo que|falando que|avisando que|dizendo|falando|que|that))\s+(.+)"#
        // "Pra ela" ends who it is for; all the rest is the message, commas and other names included: "escreve pra ela beleza, levo ele às 10".
        // Without a "que" only writing is sure: "manda pra ela duas fotos" is no message, so nothing that sends is guessed from it.
        if let m = match(verb + toPronoun + #"(\s*[,:]\s*(?:que\s+)?|\s+(?:dizendo que|falando que|avisando que|dizendo|falando|que|that)\s+|\s+)(.+)"#) {
            guard m[2].trimmingCharacters(in: .whitespaces).isEmpty else { return built(m[1], nil, m[3]) }
            return writingVerbs.contains(m[1].lowercased()) && !describesText(m[3]) ? built(m[1], nil, m[3]) : nil
        }
        if let m = match(verb + #"\s*[,:\s]\s*(?:que\s+|dizendo que\s+|dizendo\s+)?(.+)"#), here,
           !QuickCommand.normal(m[2]).contains(/^(?:ao|pra|pro|para|a|com|to)\b/) {
            return built(m[1], nil, m[2])
        }
        if let m = match(verb + #"(?:\s+(?:uma |a )?(?:mensagem(?: de resposta)?|resposta))?\s+"# + person + name + saying) { return built(m[1], m[2], m[3]) }
        // "Avisa a Ana que…", "responde o Murilo que…": these take the person without "para".
        if let m = match(#"(avisa|avise|avisar|responde|responda|tell)\s+(?:o\s+|a\s+)?"# + name + #"\s+(?:que|that)\s+(.+)"#) { return built(m[1], m[2], m[3]) }
        if let m = match(#"(responde|responda|responder|reply|escreve|escreva|manda|mande|fala|fale|diz|diga)\s+(?:que|that)\s+(.+)"#) { return built(m[1], nil, m[2]) }
        // "Manda um oi pra Ana": a greeting is words even with "um" before it.
        if let m = match(#"(manda|mande|mandar|envia|envie)\s+(?:um|uma)\s+(oi|olá|ola|bom dia|boa tarde|boa noite|beijo|abraço|abraco|obrigado|obrigada|valeu|parabéns|parabens|feliz aniversário|tchau)\s+"# + person + name) { return built(m[1], m[3], m[2]) }
        if let m = match(#"(manda|mande|mandar|envia|envie|escreve|escreva)\s+(.+?)\s+"# + person + name) {
            let first = AppIndex.fold(m[2]).split { !$0.isLetter && !$0.isNumber }.first.map(String.init) ?? ""
            // "Escreve pra Ana levo ele pra escola": the person came first, and the school is part of the message.
            return things.contains(first) || ["pra", "para", "pro", "ao", "to"].contains(first) ? nil : built(m[1], m[3], m[2])
        }
        return nil
    }

    private static let opening = #"(?:abre|abra|abrir|abrindo|abri|vai|va|entra|entre|mostra|mostre|volta|clica|clique|aperta|seleciona|selecione|procura|procure|acha|busca|quero ver|open|go to|show|find)"#

    /// "Abre a conversa com o Murilo", "entra no grupo da família": whose conversation, or nil when it is not that.
    static func opensChat(_ said: String) -> String? {
        let pattern = #"(?i)^\W*(?:flux\W+)?(?:agora\s+|me\s+|a[ií]\s+)*"# + opening + #"\s+(?:a[ií]\s+)?(?:n?[ao]\s+|em\s+|pr[ao]\s+|para\s+[ao]\s+|the\s+)?(?:minha\s+|meu\s+)?(?:conversa|bate[ -]papo|chat|grupo|contato|conversation|group)\s+(?:com\s+|with\s+|d[oae]\s+)?(?:o\s+|a\s+)?([\p{L}\p{N}’'&|. -]{2,50}?)[.!]*\s*$"#
        return captured(pattern, said)?.replacingOccurrences(of: #"(?i)\s+(?:a[ií]|pra mim|por favor|agora)$"#, with: "", options: .regularExpression)
    }

    /// "Abre o Murilo", "clica na Wendie": may be a person when the window is a list of conversations.
    static func opensSomeone(_ said: String) -> String? {
        captured(#"(?i)^\W*(?:flux\W+)?(?:agora\s+)?"# + opening + #"\s+(?:n?[ao]\s+|em\s+|pr[ao]\s+|com\s+[ao]?\s*)?([\p{L}\p{N}’'&|. -]{2,50}?)[.!]*\s*$"#, said)
    }

    /// "… no WhatsApp": the request without the app, and the name said for it. Never from inside the words to be written.
    static func app(in said: String) -> (rest: String, name: String)? {
        let apps = #"(?:whats ?app|whats|zapzap|zap|telegram|messenger|mensagens|messages|slack|discord|signal|teams|instagram)"#
        // A leading app scopes the order, never text inside what is being dictated.
        let prefix = #"(?i)^\s*(?:no|pelo|via|on|in)\s+(?:app\s+|aplicativo\s+)?("# + apps + #")\b[,:]?\s+(.+)$"#
        if let regex = try? NSRegularExpression(pattern: prefix), let match = regex.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
           let app = Range(match.range(at: 1), in: said), let words = Range(match.range(at: 2), in: said) {
            return (String(said[words]), String(said[app]))
        }
        // Nor from what follows "escreve pra ela", which needs no "que": "escreve pra ela te vi no WhatsApp".
        let dictation = "(?i)^\\W*(?:" + writingVerbs.sorted().joined(separator: "|") + ")" + toPronoun + #"(?!\s+(?:no|pelo|via|on|in)\s)"#
        if said.range(of: dictation, options: .regularExpression) != nil { return nil }
        let end = said.range(of: #"(?i)(?:\s(?:que|dizendo|falando|perguntando|that)\s|:|,)"#, options: .regularExpression)?.lowerBound ?? said.endIndex
        guard let found = String(said[..<end]).range(of: #"(?i)\s+(?:no|pelo|via|on|in)\s+(?:app\s+|aplicativo\s+)?"# + apps + #"\b"#, options: .regularExpression) else { return nil }
        let name = said[found].split(separator: " ").dropFirst().joined(separator: " ").replacingOccurrences(of: #"(?i)^(?:app|aplicativo)\s+"#, with: "", options: .regularExpression)
        return (said.replacingCharacters(in: found, with: ""), name)
    }

    private static func captured(_ pattern: String, _ said: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let found = regex.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)), let name = Range(found.range(at: 1), in: said) else { return nil }
        return String(said[name]).trimmingCharacters(in: .whitespaces)
    }

    /// "Envia", "clica enviar", "aperta o botão de enviar para a Wendie": send what is already written. The name is given when one was said.
    static func sendsNow(_ said: String) -> (Bool, to: String?) {
        let plain = QuickCommand.normal(said)
        let pattern = #"^(?:(?:clica|clique|clicar|aperta|aperte|apertar|click|press)(?: em| no| na| o| on)?(?: bo\w{0,2}ao(?: de)?)? )?(?:envia|envie|enviar|manda|mande|mandar|send)(?: a mensagem| isso| isso ai| it)?(?: (?:para|pra|pro) (?:a |o )?(.+))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern), let found = regex.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)) else { return (false, nil) }
        let name = Range(found.range(at: 1), in: plain).map { String(plain[$0]) }
        return (true, name.flatMap { pronouns.contains($0) ? nil : $0 })
    }
}

extension Screen {
    /// The field messages are written in, in any chat app.
    var composer: Control? {
        if let pinned = controls.first(where: { $0.automationID == "ChatBar_ComposerTextView" && $0.isField }) { return pinned }
        return controls.last { ["TextArea", "TextField"].contains($0.role) && QuickCommand.normal($0.label).range(of: #"\b(compor|mensagem|message|compose|responder|reply)\b"#, options: .regularExpression) != nil }
    }

    /// Who the open conversation is with, when the window says so.
    var chatName: String? {
        // Only names the app itself gives, from their beginning: a message that says "mensagens na conversa com Wendie" proves nothing.
        let own = headings + controls.filter { !$0.isNamedInside && ["Button", "PopUpButton", "MenuButton"].contains($0.role) }.map(\.label)
        for pattern in [#"(?i)^(?:mensagens na conversa com|messages in (?:the )?(?:chat|conversation) with)\s+"#, Self.calling] {
            for label in own {
                if let found = label.range(of: pattern, options: .regularExpression) { return String(label[found.upperBound...]).trimmingCharacters(in: .whitespaces) }
            }
        }
        return nil
    }

    private static let calling = #"(?i)^(?:iniciar\s+|abrir o menu d[ae]\s+|start\s+(?:an?\s+)?|open the\s+)?(?:(?:ligação|chamada)(?: de (?:voz|vídeo))? com|(?:voice |video )?call (?:menu )?(?:with|to))\s+"#

    var sendButtons: [Control] {
        controls.filter {
            $0.isEnabled && !$0.isNamedInside && ["Button", "MenuButton"].contains($0.role)
                && ["enviar", "enviar mensagem", "send", "send message"].contains(QuickCommand.normal($0.label))
        }
    }

    /// How many times these words show outside the fields. One more than before a press means the message went out.
    func copies(of body: String) -> Int {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return 0 }
        return controls.filter { !$0.isField && ($0.label.contains(body) || $0.value.contains(body)) }.count + texts.filter { $0.contains(body) }.count
    }

    var sendButton: Control? {
        let buttons = sendButtons
        return buttons.count == 1 ? buttons.first : nil
    }

    /// A missing field, a different conversation and an empty draft are three distinct outcomes.
    /// Keep punctuation and accents: "pode" and "pôde" must never authorize each other.
    func draft(in conversation: String?) -> String? {
        guard chatName == conversation, let field = composer else { return nil }
        let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "" }
        if sendButtons.isEmpty, value == field.label || ["mensagem", "message", "digite uma mensagem", "type a message", "escreva uma mensagem"].contains(value.lowercased()) {
            return ""
        }
        return value
    }

    /// The names in the list of conversations and the open one. Only what comes before the first comma: "2 mensagens não lidas" follows it.
    var people: [(name: String, control: Control?)] {
        let listed = controls.filter { ["Button", "Row", "Cell", "Group", "StaticText"].contains($0.role) && $0.isEnabled && $0.label.range(of: Self.calling, options: .regularExpression) == nil }.map { (name: Self.title($0), control: Optional($0)) }.filter { !$0.name.isEmpty && $0.name.count < 60 }
        return listed + (chatName.map { [(name: $0, control: nil)] } ?? [])
    }

    static func title(_ control: Control) -> String { control.label.components(separatedBy: " – ")[0].components(separatedBy: ",")[0].trimmingCharacters(in: .whitespaces) }

    private static func parts(_ name: String) -> [String] { AppIndex.fold(name).split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// "Murilo" may be Murilo Campos. It is not "Festa do Murilo", and "mãe" is not "Mãe do Pedro": a name that goes on with "do" is
    /// someone else unless all of it was said.
    static func mayBe(_ said: String, _ name: String) -> Bool {
        let wanted = parts(said), has = parts(name)
        guard let first = wanted.first, has.first == first else { return false }
        if wanted == has { return true }
        guard wanted.count < has.count, !["do", "da", "dos", "das", "de", "of"].contains(has[wanted.count]) else { return false }
        return wanted.allSatisfy(has.contains)
    }

    /// The name as it was said and as it is likely to be written: "minha mãe" is Mãe, "grupo da família" is Família.
    static func spellings(_ said: String) -> [String] {
        let bare = said.replacingOccurrences(of: #"(?i)^(?:(?:o|a|os|as|meu|minha|meus|minhas|my|the)\s+|(?:grupo|group)\s+(?:d[aeo]s?\s+)?)+"#, with: "", options: .regularExpression)
        return bare.isEmpty || bare == said ? [said] : [said, bare]
    }

    static func sameName(_ a: String, _ b: String) -> Bool { a == b || !parts(a).isEmpty && parts(a) == parts(b) }

    /// The one person this name stands for among those in the window, or all it could be. The whole name settles it.
    func whoIs(_ said: String) -> [String] {
        for said in Self.spellings(said) {
            let close = Set(people.map(\.name).filter { Self.mayBe(said, $0) })
            let exact = close.filter { Self.parts($0) == Self.parts(said) }
            if !close.isEmpty { return (exact.count == 1 ? exact : close).sorted() }
        }
        return []
    }

    private var names: [String] { people.map(\.name).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    /// Names that have all that was said somewhere in them ("Bruno Campos Vizinho" for "vizinho"), in the order of the list.
    func holding(_ said: String) -> [String] {
        for said in Self.spellings(said) {
            let wanted = Self.parts(said)
            let found = wanted.isEmpty ? [] : names.filter { name in wanted.allSatisfy(Self.parts(name).contains) }
            if !found.isEmpty { return found }
        }
        return []
    }

    /// Names that sound like it, as a recognizer gets them wrong: "Wedi" for Wendie. The other words said have to be there as they are.
    func soundingLike(_ said: String) -> [String] {
        let wanted = Self.parts(Self.spellings(said).last ?? said)
        guard let first = wanted.first, first.count >= 4 else { return [] }
        return names.filter { name in
            let parts = Self.parts(name)
            guard let has = parts.first, has.count >= 4, wanted.dropFirst().allSatisfy(parts.contains) else { return false }
            return has.hasPrefix(first) || first.hasPrefix(has) || has.first == first.first && Words.slips(has, first) <= (max(has.count, first.count) >= 6 ? 2 : 1)
        }
    }

    /// How many conversations in the list carry this same name.
    func count(of name: String) -> Int { people.filter { $0.name == name && $0.control?.value.isEmpty == false }.count }

    /// What tells one state of the window from another, to see whether a press did anything.
    var state: String { title + controls.map { "\($0.label)\($0.value)\($0.isOn.map(String.init) ?? "")\($0.isEnabled)" }.joined() + texts.joined() + "\(selected)" }
}
