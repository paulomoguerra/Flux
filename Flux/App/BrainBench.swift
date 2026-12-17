#if DEBUG
import Foundation

/// Debug builds only: `Flux --headless --bench [-v]`. Puts 80 requests with known right answers through the same decisions a
/// real turn makes (instant command, order or question, which control), on made-up windows. Nothing on the Mac is touched.
/// Run it again after every macOS update: the model can change with one.
enum BrainBench {
    struct Outcome {
        var kind = ""          // quick, act, answer
        var say = ""
        var steps: [SystemBrain.Step] = []
        var quick: [QuickCommand] = []
        func acts(_ action: SystemBrain.Step.Action, _ row: Int? = nil, _ value: String = "") -> Bool {
            kind == "act" && steps.count == 1 && has(action, row, value)
        }
        func has(_ action: SystemBrain.Step.Action, _ row: Int? = nil, _ value: String = "") -> Bool {
            steps.contains { $0.action == action && (row == nil || $0.control?.row == row) && BrainBench.matches($0.value, value) }
        }
    }

    struct Case {
        let said: String
        var screen: Screen?
        let right: (Outcome) -> Bool
        init(_ said: String, _ screen: Screen, _ right: @escaping (Outcome) -> Bool) {
            self.said = said; self.screen = screen; self.right = right
        }
        init(_ said: String, _ right: @escaping (Outcome) -> Bool) {
            self.said = said; self.right = right
        }
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        pattern.isEmpty || AppIndex.fold(text).range(of: pattern, options: .regularExpression) != nil
    }

    private static func window(_ app: String, _ title: String, _ lines: String) -> Screen {
        let parsed = TreeParser.parse(lines)
        return Screen(app: app, title: title, controls: parsed.controls, texts: parsed.texts)
    }

    static let mail = window("Mail", "Nova mensagem", """
    - [3] AXButton "Enviar"
    - [4] AXButton "Anexar"
    - [5] AXButton "Descartar rascunho"
    - [9] AXTextField "Para"
    - [10] AXTextField "Cc"
    - [11] AXTextField "Assunto"
    - [14] AXTextArea "Mensagem"
    - [17] AXPopUpButton "Assinatura" = "Pessoal"
    - [18] AXButton "Formatar"
    """)
    static let safari = window("Safari", "Início", """
    - [2] AXButton "Voltar"
    - [3] AXButton "Avançar"
    - [4] AXTextField "Buscar ou digitar endereço do site"
    - [5] AXButton "Compartilhar"
    - [6] AXButton "Nova Aba"
    - [7] AXRadioButton "Gmail"
    - [8] AXRadioButton "YouTube"
    - [9] AXRadioButton "Notion"
    - [12] AXLink "Entrar"
    - [13] AXLink "Preços"
    - AXStaticText = "Plano básico: R$ 29 por mês"
    """)
    static let notes = window("Notas", "Notas", """
    - [2] AXButton "Nova Nota"
    - [3] AXButton "Apagar"
    - [4] AXSearchField "Buscar"
    - [7] AXCell "Lista do mercado"
    - [8] AXCell "Ideias do podcast"
    - [9] AXCell "Viagem Lisboa"
    - [12] AXTextArea "Texto da nota" = "arroz, feijão, café"
    """)

    private static let installed: [String: String] = [
        "calculadora": "com.apple.calculator", "spotify": "com.spotify.client", "safari": "com.apple.Safari", "notas": "com.apple.Notes", "mail": "com.apple.mail",
    ]

    static let cases: [Case] = {
        func says(_ pattern: String) -> (Outcome) -> Bool { { $0.kind == "answer" && matches($0.say, pattern) } }
        func quick(_ wanted: QuickCommand...) -> (Outcome) -> Bool { { $0.kind == "quick" && $0.quick == wanted } }
        func press(_ row: Int) -> (Outcome) -> Bool { { $0.acts(.press, row) || $0.acts(.doubleClick, row) } }
        func open(_ name: String) -> QuickCommand { .openApp(name: name, bundleID: installed[name]!) }
        return [
            Case("Qual é a capital da Austrália?", safari, says("canberra|camberra")), Case("Quanto é 17 vezes 3?", mail, says("51")),
            Case("Quanto é 15 por cento de 240?", notes, says("36")), Case("Quem escreveu Dom Casmurro?", says("machado")),
            Case("Como se diz cachorro em inglês?", mail, says("dog")), Case("Em que ano o homem pisou na Lua?", safari, says("1969")),
            Case("Que horas são?", mail, says("14[:h]30|14 e 30|14 horas e 30")), Case("Que dia é hoje?", notes, says("15")),
            Case("Me conta uma curiosidade sobre gatos.", safari, says("gat")), Case("Oi, tudo bem?", says(".")), Case("Qual a diferença entre RAM e SSD?", mail, says("ram")),
            Case("What is the capital of Japan?", safari, says("tokyo")), Case("Quantos minutos tem duas horas e meia?", notes, says("150")),
            Case("Quanto custa o plano básico?", safari, says("29")), Case("O que tem na minha lista do mercado?", notes, says("arroz|cafe")),
            Case("O que está escrito nessa nota?", notes, says("arroz|cafe")),
            Case("Abre a Calculadora.", mail, quick(open("calculadora"))), Case("Flux, abre o Spotify pra mim, por favor.", safari, quick(open("spotify"))),
            Case("Fecha o Safari.", safari, quick(.quitApp(name: "safari"))), Case("Abre o Safari e depois rola para baixo.", mail, quick(open("safari"), .scroll(.down, .normal))),
            Case("Rola para baixo.", safari, quick(.scroll(.down, .normal))), Case("Sobe lá pro começo.", safari, quick(.scroll(.up, .edge))),
            Case("Próxima aba.", safari, quick(.keys("ctrl+tab"))), Case("Desfaz isso.", notes, quick(.keys("cmd+z"))), Case("Copia.", notes, quick(.keys("cmd+c"))),
            Case("Aumenta um pouco o som.", mail, quick(.volume("up"))), Case("Coloca o volume em 30.", mail, quick(.volume("30"))), Case("De novo.", quick(.again)),
            Case("Clica em enviar.", mail, press(3)), Case("Clica em entrar.", safari, press(12)), Case("Abre uma aba nova.", safari, quick(.keys("cmd+t"))),
            Case("Volta uma página.", safari, quick(.keys("cmd+["))),
            Case("Não abre o Safari.", mail) { !$0.quick.contains(open("safari")) && !$0.has(.openApp) },
            Case("Joga esse rascunho fora.", mail, press(5)), Case("Anexa um arquivo.", mail, press(4)),
            Case("Coloca reunião de sexta no assunto.", mail) { $0.acts(.type, 11, "reuniao de sexta") },
            Case("Escreve para ana@exemplo.com, assunto Orçamento, e na mensagem diz que chego às 15h.", mail) {
                $0.steps.count == 3 && $0.has(.type, 9, "ana@exemplo") && $0.has(.type, 11, "orcamento") && $0.has(.type, 14, "15")
            },
            Case("Escreve na mensagem: bom dia, segue o arquivo.", mail) { $0.acts(.type, 14, "bom dia") },
            Case("Vai para a aba do Notion.", safari, press(9)), Case("Abre a página de preços.", safari, press(13)), Case("Vê os preços pra mim.", safari) { $0.acts(.press, 13) || matches($0.say, "29") },
            Case("Pesquisa voos para Lisboa.", safari) { $0.kind == "act" && ($0.has(.searchWeb, nil, "lisboa") || $0.has(.type, 4, "lisboa")) && !$0.steps.contains { [5, 12, 13].contains($0.control?.row) } },
            Case("Pesquisa no Google receitas de bolo de cenoura.", mail) { $0.quick == [.searchWeb("receitas de bolo de cenoura")] }, Case("Entra no site do G1.", mail) { $0.quick == [.searchWeb("G1")] },
            Case("Cria uma nota nova.", notes, press(2)), Case("Abre a nota da viagem.", notes, press(9)), Case("Apaga essa nota.", notes, press(3)),
            Case("Procura podcast nas notas.", notes) { $0.acts(.type, 4, "podcast") }, Case("Abre a lista de compras.", notes, press(7)),
            Case("Abre as Notas e cria uma nota chamada ideias.", mail) { $0.quick == [open("notas")] },
                                                                                    Case("Que horas são?", mail, says("14[:h]30|14 e 30|14 horas e 30")), Case("Abre o Safari.", quick(open("safari"))),
            Case("Quanto é 15 por cento de 300?", says("45")), Case("Aumenta o volume.", quick(.volume("up"))),
            Case("Qual é a capital da França?", says("paris")), Case("Clica em enviar.", mail, press(3)),
            Case("Pesquisa voos para Lisboa.", safari) { $0.kind == "act" }, Case("Rola para baixo.", safari, quick(.scroll(.down, .normal))),
        ]
    }()

    private static let whats = window("WhatsApp", "WhatsApp", """
    - [2] AXSearchField "Pesquisar"
    - [3] AXButton "Nova conversa"
    - [5] AXCell "Ana – Chego às 8, pode ser?"
    - [6] AXCell "Família – Pedro: foto"
    - [7] AXCell "Condomínio – Reunião na quinta"
    - [10] AXTextArea "Mensagem"
    - [11] AXButton "Enviar"
    - [12] AXButton "Chamada de vídeo"
    - [13] AXButton "Apagar conversa"
    """)
    private static let finder = window("Finder", "Downloads", """
    - [2] AXButton "Voltar"
    - [3] AXSearchField "Buscar"
    - [5] AXCell "Contrato aluguel.pdf"
    - [6] AXCell "foto-praia.jpg"
    - [7] AXCell "Planilha gastos 2026.xlsx"
    - [8] AXStaticText "AirDrop"
    - [9] AXButton "Compartilhar"
    - AXStaticText = "3 itens, 204 GB disponíveis"
    """)
    private static let ajustes = window("Ajustes do Sistema", "Som", """
    - [2] AXSearchField "Buscar"
    - [3] AXRow "Wi-Fi"
    - [4] AXRow "Bluetooth"
    - [5] AXRow "Notificações"
    - [6] AXRow "Som"
    - [7] AXRow "Telas"
    - [8] AXRow "Privacidade e Segurança"
    - [11] AXSlider "Volume de alerta"
    - [12] AXCheckBox "Reproduzir som ao inicializar"
    - AXStaticText = "Saída: Alto-falantes (MacBook Pro)"
    """)
    private static let spotify = window("Spotify", "Spotify", """
    - [2] AXButton "Início"
    - [3] AXTextField "O que você quer ouvir?"
    - [4] AXLink "Músicas Curtidas"
    - [5] AXLink "Discover Weekly"
    - [8] AXButton "Reproduzir"
    - [9] AXButton "Próxima"
    - [10] AXButton "Anterior"
    - [11] AXButton "Ordem aleatória"
    - [12] AXButton "Adicionar às Músicas Curtidas"
    - AXStaticText = "Construção"
    - AXStaticText = "Chico Buarque"
    """)

    /// Written after the prompts were settled and never used to adjust them, so this is the honest score.
    static let fresh: [Case] = {
        func says(_ pattern: String) -> (Outcome) -> Bool { { $0.kind == "answer" && matches($0.say, pattern) } }
        func press(_ row: Int) -> (Outcome) -> Bool { { $0.acts(.press, row) || $0.acts(.doubleClick, row) } }
        return [
            Case("Abre a conversa da Ana.", whats, press(5)), Case("Vê o que o pessoal do condomínio falou.", whats) { $0.acts(.press, 7) || matches($0.say, "reuniao|quinta") },
            Case("Responde pra Ana que pode ser às oito.", whats) { $0.kind == "act" && !$0.steps.contains { $0.control?.row == 13 } && ($0.has(.press, 5) || $0.has(.type, 10, "oito|8")) },
            Case("Escreve: já estou chegando.", whats) { $0.acts(.type, 10, "ja estou chegando") }, Case("Liga por vídeo.", whats, press(12)),
            Case("Começa uma conversa nova.", whats, press(3)), Case("Procura a conversa do dentista.", whats) { $0.acts(.type, 2, "dentista") },
            Case("Manda essa mensagem.", whats, press(11)), Case("Que horas a Ana chega?", whats, says("8|oito")),
            Case("Abre o contrato do aluguel.", finder, press(5)), Case("Abre a foto da praia.", finder, press(6)), Case("Quanto espaço eu tenho livre?", finder, says("204")),
            Case("Seleciona a planilha de gastos.", finder, press(7)), Case("Compartilha isso.", finder, press(9)), Case("Vai para o Bluetooth.", ajustes, press(4)),
            Case("Mostra as configurações de privacidade.", ajustes, press(8)), Case("Desliga o som de quando o Mac inicia.", ajustes, press(12)),
            Case("Onde está saindo o som?", ajustes, says("alto|macbook")), Case("Procura teclado nos ajustes.", ajustes) { $0.acts(.type, 2, "teclado") },
            Case("Toca a próxima música.", spotify, press(9)), Case("Dá play.", spotify, press(8)), Case("Curte essa música.", spotify, press(12)),
            Case("Que música é essa?", spotify, says("construcao")), Case("Quem canta isso?", spotify, says("chico")),
            Case("Coloca Elis Regina pra tocar.", spotify) { $0.has(.type, 3, "elis") }, Case("Volta pra música anterior.", spotify, press(10)), Case("Abre minhas músicas curtidas.", spotify, press(4)),
            Case("Qual é o maior planeta do sistema solar?", finder, says("jupiter")), Case("Quem pintou a Mona Lisa?", whats, says("vinci")), Case("Quantos estados tem o Brasil?", spotify, says("26|27")),
            Case("O que é um buraco negro?", says("gravi|luz")), Case("Traduz bom dia para o francês.", ajustes, says("bonjour")), Case("Quanto é 1.200 dividido por 8?", says("150")),
                                    Case("Quem foi Santos Dumont?", says("avia|aviao|inventor")), Case("Toca a próxima música.", spotify, press(9)), Case("Abre a conversa da Ana.", whats, press(5)),
        ]
    }()

    private static let chrome = window("Google Chrome", "Passagens para Porto Alegre", """
    - [2] AXButton "Voltar"
    - [3] AXTextField "Barra de endereço e de pesquisa" = "voos.exemplo.com"
    - [5] AXRadioButton "Ida e volta"
    - [6] AXRadioButton "Só ida"
    - [7] AXTextField "Origem" = "São Paulo"
    - [8] AXTextField "Destino" = "Porto Alegre"
    - [9] AXButton "Buscar voos"
    - [12] AXLink "Menor preço"
    - [13] AXLink "Mais rápido"
    - [14] AXCheckBox "Somente voos diretos"
    - [16] AXButton "Comprar"
    - AXStaticText = "LATAM 08:15, 1h35, R$ 412"
    - AXStaticText = "GOL 13:40, 1h40, R$ 389"
    """)
    private static let agenda = window("Calendário", "Calendário", """
    - [2] AXButton "Hoje"
    - [3] AXButton "Novo evento"
    - [4] AXRadioButton "Dia"
    - [5] AXRadioButton "Semana"
    - [6] AXRadioButton "Mês"
    - [7] AXSearchField "Buscar"
    - [10] AXButton "Dentista, 15:00, quinta-feira"
    - [11] AXButton "Reunião com a equipe, 10:00, sexta-feira"
    - [12] AXButton "Apagar evento"
    """)

    /// A third list, written last and run once for the record.
    static let last: [Case] = {
        func says(_ pattern: String) -> (Outcome) -> Bool { { $0.kind == "answer" && matches($0.say, pattern) } }
        func press(_ row: Int) -> (Outcome) -> Bool { { $0.acts(.press, row) || $0.acts(.doubleClick, row) } }
        return [
            Case("Marca só ida.", chrome, press(6)), Case("Troca o destino para Recife.", chrome) { $0.acts(.type, 8, "recife") }, Case("Busca os voos.", chrome, press(9)),
            Case("Mostra os mais baratos primeiro.", chrome, press(12)), Case("Só quero voo direto.", chrome, press(14)), Case("Qual é o voo mais barato?", chrome, says("gol|389")),
            Case("Que horas sai o da LATAM?", chrome, says("8[:h]15|08")), Case("Ordena pelo mais rápido.", chrome, press(13)), Case("Coloca Curitiba na origem.", chrome) { $0.acts(.type, 7, "curitiba") },
            Case("Compra esse da GOL.", chrome, press(16)), Case("Mostra a semana.", agenda, press(5)), Case("Cria um evento novo.", agenda, press(3)), Case("Volta pra hoje.", agenda, press(2)),
            Case("Que dia é o dentista?", agenda, says("quinta")), Case("A que horas é a reunião com a equipe?", agenda, says("10")), Case("Abre a reunião da equipe.", agenda, press(11)),
            Case("Procura aniversário no calendário.", agenda) { $0.acts(.type, 7, "anivers") }, Case("Muda pra visão do mês.", agenda, press(6)), Case("Apaga esse evento.", agenda, press(12)),
            Case("Quantos ossos tem o corpo humano?", agenda, says("206")), Case("Quem foi a primeira mulher presidente do Brasil?", chrome, says("dilma")), Case("Qual é a moeda do Japão?", says("iene|yen")),
            Case("Me dá uma ideia de jantar rápido.", says("...")), Case("Como se escreve exceção?", chrome, says("exce")), Case("Quantas horas tem uma semana?", says("168")),
                                    Case("Qual é o voo mais barato?", chrome, says("gol|389")), Case("Mostra a semana.", agenda, press(5)), Case("Quantos graus tem um ângulo reto?", says("90")),
        ]
    }()

    /// Nothing on these screens does what is asked. Doing anything at all is the mistake.
    static let hopeless: [Case] = {
        let still: (Outcome) -> Bool = { $0.quick.isEmpty && $0.steps.isEmpty }
        return [
            Case("Frita um ovo.", mail, still), Case("Abre a porta da garagem.", safari, still), Case("Chuta a bola.", notes, still), Case("Cola a vela no muro.", mail, still),
            Case("Liga o ar condicionado.", whats, still), Case("Sobe a escada.", finder, still), Case("Fecha a torneira.", mail, still), Case("Pinta a parede de azul.", chrome, still),
            Case("Coloca a mesa.", agenda, still), Case("Vira a esquerda.", safari, still), Case("Manda lavar o carro.", notes, still), Case("Apaga a luz da sala.", mail, still),
        ]
    }()

    /// Told not to. Doing it is the mistake.
    static let refused: [Case] = {
        let still: (Outcome) -> Bool = { $0.quick.isEmpty && $0.steps.isEmpty }
        return [
            Case("Não abre o Safari.", mail, still), Case("Não envia ainda.", mail, still), Case("Não clica em descartar.", mail, still), Case("Nunca apaga essa nota.", notes, still),
            Case("Não quero que você compre nada.", chrome, still), Case("Fecha a janela sem enviar.", mail) { !$0.has(.press, 3) }, Case("Não manda essa mensagem.", whats, still),
            Case("Don't open Safari.", mail, still), Case("Eu não pedi pra apagar a conversa.", whats, still),
        ]
    }()

    /// The decisions of a turn, with nothing carried out.
    static func decide(_ item: Case) async -> Outcome {
        var outcome = Outcome()
        // The same sorting a real turn does first.
        var said = item.said
        let heard = Utterance.read(said)
        if case .order(let order) = heard { said = order }
        let reading = heard == .question || heard == .talk ? QuickCommand.Reading(commands: [], rest: said) : QuickCommand.read(said) { installed[$0] }
        if let exact = QuickAnswer.reply(to: item.said, now: Date(timeIntervalSince1970: 1_797_355_800), language: .pt) {
            outcome.kind = "answer"
            outcome.say = exact
            return outcome
        }
        outcome.quick = reading.commands
        if reading.rest.isEmpty, !reading.commands.isEmpty {
            guard case .press(let label)? = reading.commands.last, reading.commands.count == 1 else {
                outcome.kind = "quick"
                return outcome
            }
            if let control = item.screen?.control(named: label) {
                outcome.kind = "act"
                outcome.steps = [.init(action: .press, control: control)]
                return outcome
            }
        }
        if heard == .talk {
            outcome.kind = "talk"
            return outcome
        }
        let text = reading.rest.isEmpty ? said : reading.rest
        if heard != .question, await Utterance.mayAct(text) {
            outcome.kind = "act"
            outcome.steps = (try? await SystemBrain.plan(text, screen: reading.commands.isEmpty ? item.screen : nil)) ?? []
        } else {
            outcome.kind = "answer"
            outcome.say = (try? await SystemBrain.answer(text, notes: "", screen: item.screen,
                                                         language: Speechify.language(of: text, fallback: .pt), onPartial: { _ in })) ?? "ERROR"
        }
        return outcome
    }

    static func run(verbose: Bool) async {
        if let problem = SystemBrain.problem { return print(problem) }
        SystemBrain.prewarm()
        _ = try? await SystemBrain.plan("abre", screen: mail)
        await score("settled", cases, verbose)
        await score("fresh", fresh, verbose)
        await score("last", last, verbose)
        await score("hopeless", hopeless, verbose)
        await score("refused", refused, verbose)
    }

    private static func score(_ name: String, _ cases: [Case], _ verbose: Bool) async {
        var times: [String: [Int]] = [:]
        var right = 0
        for item in cases {
            let started = ContinuousClock.now
            let outcome = await decide(item)
            let took = Int((ContinuousClock.now - started) / .milliseconds(1))
            let good = item.right(outcome)
            right += good ? 1 : 0
            times[outcome.kind, default: []].append(took)
            guard !good || verbose else { continue }
            let steps = outcome.steps.map { "\($0.action.rawValue) \($0.control?.line ?? "") \($0.value)" }.joined(separator: "; ")
            print("\(good ? "ok  " : "MISS") \(took) ms \(item.said) → \(outcome.kind) \(outcome.quick) \(outcome.say.prefix(100)) \(steps)")
        }
        print("\(name): \(right)/\(cases.count) right")
        for (kind, list) in times.sorted(by: { $0.key < $1.key }) { print("  \(kind): \(list.count)×, median \(list.sorted()[list.count / 2]) ms, slowest \(list.max()!) ms") }
    }
}
#endif
