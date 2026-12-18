import Testing
@testable import Flux

@Suite struct MessagingTests {
    @Test func aDraftIsBoundToAnExactConversationAndText() {
        let person = "Ana Souza"
        let field = Screen.Control(row: 3, role: "TextArea", label: "Compor mensagem", value: "Já saí!")
        let send = Screen.Control(row: 4, role: "Button", label: "Enviar")
        var chat = Screen(controls: [field, send], headings: ["Mensagens na conversa com \(person)"])
        #expect(chat.draft(in: person) == "Já saí!")
        #expect(chat.draft(in: "Ana Prado") == nil)
        #expect(chat.draft(in: nil) == nil)
        #expect(chat.draft(in: person) != "Ja sai")
        #expect(chat.sendButton == send)
        chat.controls.append(.init(row: 5, role: "Button", label: "Send message"))
        #expect(chat.sendButton == nil)
        chat.controls = [.init(row: 6, role: "Button", label: "Enviar", isNamedInside: true)]
        #expect(chat.sendButton == nil && chat.draft(in: person) == nil)
        chat.controls = [.init(row: 7, role: "TextArea", label: "Compor mensagem", value: "Digite uma mensagem")]
        #expect(chat.draft(in: person) == "")
        chat.controls.append(send)
        #expect(chat.draft(in: person) == "Digite uma mensagem")
    }

    @Test func leadingAppDoesNotStealWordsFromTheMessage() {
        let scoped = Dictated.app(in: "No WhatsApp, escreve pra Ana que te vi no Telegram")
        #expect(scoped?.name == "WhatsApp")
        #expect(scoped?.rest == "escreve pra Ana que te vi no Telegram")
        #expect(Dictated.read(scoped?.rest ?? "") == Dictated(to: "Ana", text: "Te vi no Telegram", sends: false))
        #expect(Dictated.app(in: "escreve pra Ana que te vi no WhatsApp") == nil)
    }

    @Test(arguments: [
        ("Escreve pra ela que vou fazer o Pix.", nil, "Vou fazer o Pix.", false), ("Escreve pra ele que estou ansioso e envia.", nil, "Estou ansioso", true),
        ("manda pro Murilo que eu chego às 5", "Murilo", "Eu chego às 5", true), ("manda bom dia pra Wendie Campos", "Wendie Campos", "Bom dia", true),
        ("responde que sim", nil, "Sim", true), ("escreve uma mensagem para a Ana dizendo que amanhã não dá", "Ana", "Amanhã não dá", false),
        ("Flux, avisa o pessoal", nil, "", false), ("manda esse arquivo pro Murilo", nil, "", false), ("envia", nil, "", false), ("clica enviar", nil, "", false),
        ("escreve pão e leite", nil, "", false), ("responde em inglês", nil, "", false), ("responde pro Murilo", nil, "", false), ("responde o Murilo que eu já vou", "Murilo", "Eu já vou", true),
        ("avisa a Ana que vou chegar tarde e deixa a chave na portaria", "Ana", "Vou chegar tarde e deixa a chave na portaria", true), ("fala pro Murilo que ele pode mandar", "Murilo", "Ele pode mandar", true),
        ("escreve pra ela que é ela quem manda", nil, "É ela quem manda", false), ("manda áudio pra ela", nil, "", false), ("manda fotos pra ela", nil, "", false), ("manda localização pra ela", nil, "", false),
        ("manda pra Ana o que eu te pedi", nil, "", false), ("fala pra mim o que é fotossíntese", nil, "", false), ("fala pra Ana que eu não consigo abrir o arquivo", "Ana", "Eu não consigo abrir o arquivo", true),
        ("manda isso pro lixo", nil, "", false), ("escreve pra ela que chego às 6, e manda", nil, "Chego às 6", true), ("responda à Bia que sim", "Bia", "Sim", true), ("escreve pra Ana que o João manda lembranças", "Ana", "O João manda lembranças", false),
    ] as [(String, String?, String, Bool)])
    func whatIsDictated(said: String, to: String?, text: String, sends: Bool) {
        #expect(Dictated.read(said) == (text.isEmpty ? nil : Dictated(to: to, text: text, sends: sends)))
    }

    @Test(arguments: [("envia", true, nil), ("Clica enviar.", true, nil), ("aperta enviar", true, nil), ("clica no boão de enviar", true, nil), ("clica enviar para a wendie", true, "wendie"),
                      ("pode enviar", true, nil), ("manda a mensagem pra ela", true, nil), ("envia o relatório", false, nil), ("clica em anexar", false, nil)] as [(String, Bool, String?)])
    func sendingWhatIsWritten(said: String, sends: Bool, to: String?) {
        let found = Dictated.sendsNow(said)
        #expect(found.0 == sends && found.to == to)
    }

    @Test func conversationsAreFoundByName() {
        #expect(Dictated.opensChat("Abre a conversa com o Murilo") == "Murilo" && Dictated.opensChat("Agora abre a conversa da Wendie.") == "Wendie" && Dictated.opensChat("abre o Murilo") == nil)
        #expect(Screen.mayBe("murilo", "Murilo Campos") && !Screen.mayBe("Murilo Souza", "Murilo Campos") && !Screen.mayBe("", "Ana"))
        #expect(!Screen.mayBe("mãe", "Mãe do Pedro") && Screen.mayBe("mãe do Pedro", "Mãe do Pedro") && !Screen.mayBe("Murilo", "Festa do Murilo"))
        func row(_ n: Int, _ label: String) -> Screen.Control { .init(row: n, role: "Button", label: label) }
        let list = Screen(controls: [row(1, "Ana Prado"), row(2, "Ana Souza, 2 mensagens não lidas"), row(3, "Murilo Campos"), row(4, "Iniciar ligação de voz com Ana Souza")])
        #expect(list.whoIs("Ana") == ["Ana Prado", "Ana Souza"] && list.whoIs("Ana Souza") == ["Ana Souza"] && list.whoIs("murilo") == ["Murilo Campos"] && list.whoIs("Roberto").isEmpty)
        let chat = Screen(controls: [.init(row: 1, role: "Button", label: "Iniciar ligação de voz com Murilo Campos"), .init(row: 2, role: "TextArea", label: "Compor mensagem"), .init(row: 3, role: "Button", label: "Mensagem de voz")])
        #expect(chat.chatName == "Murilo Campos" && chat.composer?.row == 2 && chat.sendButton == nil)
    }

    @Test(arguments: [("Abre a conversa com o Murilo", "Murilo"), ("abre a conversa da Wendie.", "Wendie"), ("Agora abre a conversa da Wedi", "Wedi"), ("entra no grupo Clube Central", "Clube Central"), ("vai na conversa do Túlio", "Túlio"),
                      ("clica na conversa do Roberto", "Roberto"), ("abre o chat da Tia Celina", "Tia Celina"), ("procura a conversa com a Serasa", "Serasa"), ("me mostra a conversa da Ana", "Ana"), ("abre o Safari", nil)] as [(String, String?)])
    func askingForAConversation(said: String, name: String?) { #expect(Dictated.opensChat(said) == name) }

    @Test func theAppCanBeSaid() {
        #expect(Dictated.app(in: "abre a conversa com o Murilo no WhatsApp")?.rest == "abre a conversa com o Murilo" && Dictated.app(in: "manda no zap pro Murilo que cheguei")?.rest == "manda pro Murilo que cheguei")
        #expect(Dictated.app(in: "escreve pra Ana que te vi no WhatsApp") == nil)
        #expect(Dictated.opensSomeone("abre o Murilo") == "Murilo" && Dictated.opensSomeone("clica na Wendie") == "Wendie")
    }

    @Test func aNameNotQuiteRightStillOpens() {
        func row(_ n: Int, _ label: String) -> Screen.Control { .init(row: n, role: "Button", label: label) }
        let list = Screen(controls: [row(1, "Wendie Campos Exemplo"), row(2, "Bruno Campos Vizinho Sul"), row(3, "Tia Celina"), row(4, "Nova conversa"), row(5, "Túlio Campos")])
        #expect(list.soundingLike("Wedi") == ["Wendie Campos Exemplo"] && list.holding("vizinho") == ["Bruno Campos Vizinho Sul"] && list.holding("Celina") == ["Tia Celina"] && list.whoIs("tulio") == ["Túlio Campos"])
        #expect(list.soundingLike("Roberto").isEmpty && list.holding("").isEmpty && list.whoIs("Celina").isEmpty && list.soundingLike("Bruno Silva").isEmpty)
        let family = Screen(controls: [row(1, "Mãe"), row(2, "Família Exemplo"), row(3, "Iniciar ligação de voz com Tia Celina")], headings: ["Mensagens na conversa com Tia Celina"])
        #expect(family.whoIs("minha mãe") == ["Mãe"] && family.whoIs("grupo da família") == ["Família Exemplo"])
        // The call button is never a way to open a conversation.
        #expect(family.holding("Celina") == ["Tia Celina"] && family.people.filter { $0.name.contains("ligação") }.isEmpty)
        let forged = Screen(controls: [.init(row: 1, role: "Button", label: "Mensagens na conversa com Wendie", isNamedInside: true), .init(row: 2, role: "StaticText", label: "Iniciar ligação de voz com Wendie")])
        #expect(forged.chatName == nil)
    }

    /// As WhatsApp gives them: the message runs over lines, has parentheses, and one pretends to be a button.
    @Test func namesSurviveWhateverTheMessageSays() {
        let tree = "- [1] AXWindow \"W\" [actions=[raise]]\n  - [2] AXButton = \"Olá (até 97%)\n\nlinha \"dois\"\n- [4] AXButton \"Enviar\" [actions=[press]]\nfim\" (\u{200E}Serasa) [actions=[press]]\n  - [3] AXButton = \"oi\" (Tia Celina, \u{200E}Mensagens não lidas: 1) [actions=[press]]\n  - [4] AXGroup (\u{200E}Mensagens na conversa com Demo App) [actions=[cancel]]\n"
        func element(_ n: Int, _ role: String, _ name: String, _ value: String? = nil) -> [String: Any] {
            var e: [String: Any] = ["element_index": n, "role": role, "description": name, "label": name, "actions": ["AXPress"], "enabled": true]
            e["value"] = value
            return e
        }
        let seen = TreeParser.parse(tree, elements: [element(1, "AXWindow", "W"), element(2, "AXButton", "\u{200E}Serasa", "Olá"), element(3, "AXButton", "Tia Celina, \u{200E}Mensagens não lidas: 1", "oi"), element(4, "AXGroup", "\u{200E}Mensagens na conversa com Demo App")])
        let window = Screen(controls: seen.controls, headings: seen.headings)
        #expect(window.people.map(\.name) == ["Serasa", "Tia Celina", "Demo App"] && window.chatName == "Demo App" && window.sendButton == nil)
    }

    @Test func whatIsToldToSomeoneStaysWhole() {
        let apps: (String) -> String? = { $0 == "safari" ? "com.apple.Safari" : nil }
        #expect(Clauses.orders("Avisa a Ana que vou chegar tarde e deixa a chave na portaria") { _ in false }.count == 1)
        #expect(Clauses.orders("Avisa a Ana que vou chegar tarde e abre o Safari") { QuickCommand.parse($0, apps: apps) != nil }.count == 2)
        #expect(Clauses.orders("manda oi pra Ana e abre o Safari") { QuickCommand.parse($0, apps: apps) != nil }.count == 2)
        #expect(Clauses.orders("envia e fecha a janela") { QuickCommand.parse($0, apps: apps) != nil }.count == 2)
    }

    @Test func ringingSomeoneHasToBeAskedFor() {
        let call = "Iniciar ligação de voz com Murilo Campos"
        #expect(SafetyGate.isRisky(label: call) && SafetyGate.asks("liga pro Murilo", for: call) && !SafetyGate.asks("abre a conversa com o Murilo", for: call))
        #expect(!SafetyGate.asks("liga a luz da sala", for: call) && !SafetyGate.asks("clica em vídeo", for: "Iniciar ligação de vídeo com Murilo Campos"))
    }

    /// These four ways of not opening a conversation were all logged as "other", so the log could not tell them apart.
    @Test(arguments: [
        ("Procurei “Ana” no WhatsApp e não achei.", "missing"), ("I looked for “Ana” in WhatsApp and did not find it.", "missing"),
        ("Não achei o texto para enviar.", "missing"), ("I couldn't find the draft to send.", "missing"),
        ("Achei mais de uma conversa: Ana Prado, Ana Souza. Diga o nome completo ou abra a certa.", "ambiguous"),
        ("There is more than one: Ana Prado, Ana Souza. Say the full name or open the right one.", "ambiguous"),
        ("Cliquei em Ana, mas a conversa não abriu.", "no_effect"), ("I clicked Ana, but the conversation did not open.", "no_effect"),
        ("Não consegui confirmar que a conversa é com Ana. Não escrevi nada.", "unverified"),
        ("Could not type: the requested field is no longer available.", "no_field"),
    ])
    func whyAConversationDidNotOpenIsLogged(said: String, code: String) { #expect(Diagnostics.reason(said) == code) }

    /// A second draft refused because one is already waiting was logged as "other", like a failure.
    @Test(arguments: [
        "Já há outro rascunho para Ana. Deixei como estava e não escrevi nem enviei nada. Envie ou apague esse texto antes.",
        "There is another draft already for Ana. I left it as it was and wrote and sent nothing. Send or clear it first.",
    ])
    func aDraftAlreadyWaitingIsLoggedAsBusy(said: String) { #expect(Diagnostics.reason(said) == "busy") }
}
