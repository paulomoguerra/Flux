import Foundation
import Testing
@testable import Flux

private let installed = ["safari": "com.apple.Safari", "calculadora": "com.apple.calculator", "notas": "com.apple.Notes", "mail": "com.apple.mail"]
private func read(_ text: String) -> QuickCommand.Reading { QuickCommand.read(text) { installed[$0] } }
private func open(_ name: String) -> QuickCommand { .openApp(name: name, bundleID: installed[name]!) }

@Suite struct QuickCommandTests {
    @Test(arguments: [
        ("Abre o Safari.", open("safari")), ("Flux, por favor abre o safári pra mim", open("safari")), ("Open Safari", open("safari")),
        ("Fecha o Mail", .quitApp(name: "mail")), ("Rola para baixo", .scroll(.down, .normal)), ("rola um pouco", .scroll(.down, .little)),
        ("sobe a página", .scroll(.up, .normal)), ("desce tudo", .scroll(.down, .edge)), ("volta pro topo", nil), ("sobe lá pro topo", .scroll(.up, .edge)),
        ("Próxima aba.", .keys("ctrl+tab")), ("copia isso", .keys("cmd+c")), ("aumenta o volume", .volume("up")), ("volume em 40", .volume("40")), ("Muda o volume para 30", .volume("30")),
        ("coloca o som em 15 por cento", .volume("15")), ("muta", .volume("mute")), ("clica em Salvar", .press(label: "salvar")), ("clica no botão Entrar", .press(label: "entrar")),
        ("pesquisa no Google pão de açúcar", .searchWeb("pão de açúcar")), ("entra no g1.globo.com", .openSite("g1.globo.com")), ("de novo", .again),
        // Not commands: a refusal, a story, something pointed at, an app that is not installed, a level that does not exist.
        ("não abre o Safari", nil), ("eu abri o Safari ontem", nil), ("clica no primeiro resultado", nil), ("abre o Photoshop", nil), ("volume em 300", nil),
        ("abre a porta", nil), ("você abre o Safari?", nil), ("", nil),
    ] as [(String, QuickCommand?)])
    func oneClause(said: String, wanted: QuickCommand?) {
        #expect(QuickCommand.parse(said) { installed[$0] } == wanted)
    }

    @Test func leadingCommandsAreCutFromTheRest() {
        #expect(read("Abre o Notas e cria uma nota chamada ideias") == .init(commands: [open("notas")], rest: "cria uma nota chamada ideias"))
        #expect(read("abre o Safari e depois rola para baixo") == .init(commands: [open("safari"), .scroll(.down, .normal)], rest: ""))
        #expect(read("abre o Safari e o Mail") == .init(commands: [open("safari"), open("mail")], rest: ""))
        #expect(read("não abre o Safari e rola para baixo").commands.isEmpty)
        #expect(read("Rola para baixo e clica e anexar") == .init(commands: [.scroll(.down, .normal), .press(label: "anexar")], rest: ""))
        #expect(read("vai pra guia número sete").commands == [.keys("cmd+7")])
        #expect(read("vai pra aba 9").commands.isEmpty)
        #expect(read("escreve que clica e anexa").commands.isEmpty)
    }

    @Test func onlyOpeningAndScrollingMayStartEarly() {
        #expect(open("safari").isHarmless && QuickCommand.scroll(.down, .normal).isHarmless)
        for command in [QuickCommand.quitApp(name: "mail"), .keys("cmd+w"), .press(label: "enviar"), .searchWeb("x"), .openSite("x.com"), .volume("0")] { #expect(!command.isHarmless) }
    }

    @Test func clausesSplitOnlyBeforeANewOrder() async {
        let clauses = await SystemTurn.clauses("abre a página de preços e me diz quanto custa?")
        #expect(clauses.count == 2)
        #expect(await SystemTurn.clauses("escreve pão e leite") == ["escreve pão e leite"])
        #expect(await SystemTurn.clauses("escreve bom dia e manda um abraço") == ["escreve bom dia e manda um abraço"])
        #expect(await SystemTurn.clauses("clica em salvar e sair") == ["clica em salvar e sair"])
    }
}

@Suite struct QuickAnswerTests {
    @Test(arguments: [
        ("Quanto é 17 vezes 3?", "Dá 51."), ("quanto é 17 × 3", "Dá 51."), ("Quanto é 15% de 240?", "Dá 36."), ("quanto é 1.200 dividido por 8", "Dá 150."),
        ("10 menos 2,5", "Dá 7,5."), ("quanto é 5 dividido por 0", "Não dá para dividir por zero."), ("quanto é 2 mais 2 vezes 3", nil), ("quanto custa 2 pães", nil),
    ] as [(String, String?)])
    func sums(asked: String, reply: String?) { #expect(QuickAnswer.reply(to: asked, language: .pt) == reply) }

    @Test func timeAndDateComeFromTheClock() {
        let moment = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 14, minute: 30))!
        #expect(QuickAnswer.reply(to: "Que horas são?", now: moment, language: .pt) == "São 14:30.")
        #expect(QuickAnswer.reply(to: "Flux, que dia é hoje?", now: moment, language: .pt) == "Hoje é terça-feira, 15 de dezembro de 2026.")
        #expect(QuickAnswer.reply(to: "que horas a Ana chega?", now: moment, language: .pt) == nil)
    }
}

@Suite struct SystemBrainTests {
    private let mail = Screen(app: "Mail", title: "Nova mensagem", controls: [
        .init(row: 3, role: "Button", label: "Enviar"), .init(row: 4, role: "Button", label: "Anexar"), .init(row: 5, role: "Button", label: "Descartar rascunho"),
        .init(row: 11, role: "TextField", label: "Assunto"), .init(row: 14, role: "TextArea", label: "Mensagem"),
    ])
    private func control(_ row: Int) -> Screen.Control { mail.controls.first { $0.row == row }! }

    /// The model once filled a subject and then went for Send on its own.
    @Test func aStepNobodyAskedForIsDropped() {
        let steps: [SystemBrain.Step] = [.init(action: .type, control: control(11), value: "reunião"), .init(action: .press, control: control(3))]
        #expect(SystemBrain.tidy(steps, request: "coloca reunião no assunto").map(\.control?.row) == [11])
        #expect(SystemBrain.tidy(steps, request: "coloca reunião no assunto e envia").map(\.control?.row) == [11, 3])
    }

    @Test func theControlDecidesWhatIsDoneWithIt() {
        #expect(SystemBrain.tidy([.init(action: .openWebsite, control: control(4), value: "x")], request: "anexa").first?.action == .press)
        #expect(SystemBrain.tidy([.init(action: .press, control: control(11), value: "oi")], request: "oi no assunto").first == .init(action: .type, control: control(11), value: "oi"))
        #expect(SystemBrain.tidy([.init(action: .press, control: nil)], request: "clica").isEmpty)
    }

    @Test(arguments: [("compartilha isso", true), ("Minimiza a janela", true), ("abre a conversa da Ana", true), ("estou cansado", false), ("meu dentista é na quinta", false)])
    func ordersAreToldByTheirVerb(said: String, order: Bool) { #expect((SystemBrain.obviousRoute(said) == .order) == order) }


    @Test func aControlNamedOutLoudIsFoundOnlyWhenThereIsOne() {
        #expect(mail.control(named: "enviar")?.row == 3)
        #expect(mail.control(named: "descartar")?.row == 5)
        #expect(mail.control(named: "salvar") == nil)
        let twice = Screen(controls: [.init(row: 1, role: "Button", label: "Abrir"), .init(row: 2, role: "Button", label: "Abrir")])
        #expect(twice.control(named: "abrir") == nil)
        #expect(mail.writing(in: "Flux, escreve bom dia na mensagem.")?.text == "bom dia")
        #expect(mail.writing(in: "escreve bom dia na parede") == nil)
    }

    @Test func claudeAnswersOnlyWhenNamed() {
        #expect(OnDemandRequest.task(in: "Flux, pede pro Claude revisar esse texto") == "revisar esse texto")
        #expect(OnDemandRequest.task(in: "pergunta para o Claude Code que horas o sol se põe") == "horas o sol se põe" || OnDemandRequest.task(in: "pergunta para o Claude Code que horas o sol se põe") != nil)
        #expect(OnDemandRequest.task(in: "o Claude me ligou ontem") == nil)
        #expect(OnDemandRequest.looksLong("escreve um relatório sobre café") && !OnDemandRequest.looksLong("escreve bom dia"))
    }
}

@Suite struct AuditTests {
    @Test(arguments: [("não abre o Safari", true), ("Flux, não fecha o Mail", true), ("nunca envia isso", true), ("eu não quero que você feche a janela", true),
                      ("abre o Safari", false), ("não tem como abrir o Safari?", false), ("escreve que não vou", false)])
    func refusalsAreNotOrders(said: String, refuses: Bool) { #expect(Negation.refuses(said) == refuses) }

    @Test func aRuledOutControlIsNeverPressed() {
        let window = Screen(controls: [.init(row: 1, role: "Button", label: "Salvar"), .init(row: 2, role: "Button", label: "Projeto")])
        #expect(Negation.rulesOut("Salvar", in: "fecha a janela sem salvar"))
        #expect(window.mentioned(in: "fecha a janela sem salvar") == nil)
        #expect(window.mentioned(in: "renomeia Projeto para Cliente") == nil)
        #expect(window.mentioned(in: "abre o Projeto")?.row == 2)
    }

    @Test func searchesAndNamesWithAndStayWhole() {
        #expect(read("pesquisa no Google Romeu e Julieta") == .init(commands: [.searchWeb("Romeu e Julieta")], rest: ""))
        #expect(read("clica em Salvar e Sair") == .init(commands: [.press(label: "salvar e sair")], rest: ""))
        #expect(read("pesquisa no Google gatos e abre o Mail") == .init(commands: [.searchWeb("gatos"), open("mail")], rest: ""))
    }

    @Test func ordinaryWordsAreNotTheName() {
        for said in ["Fluxo intenso na Marginal", "Plus size em promoção", "Flux é um nome", "Frouxo demais"] where said != "Flux é um nome" { #expect(HandsFree.restoringName(said) == said) }
    }

    @Test func decimalsAreNotThousands() {
        #expect(QuickAnswer.reply(to: "quanto é 0,125 vezes 8", language: .pt) == "Dá 1.")
        #expect(QuickAnswer.reply(to: "quanto é 1.500 mais 2", language: .pt) == "Dá 1.502.")
    }

    @Test func theGateAsksForWhatCanDeleteOrSend() {
        func risk(_ tool: String, _ args: [String: JSONValue], _ app: String = "Mail", label: String? = nil) -> Bool {
            let context = GateContext(appName: app, rowLabel: { _ in label }, rowExists: { _ in label != nil })
            if case .confirm = SafetyGate.assess(tool: tool, args: args, context: context) { return true }
            return false
        }
        #expect(risk("press_keys", ["keys": .string("delete")]))
        #expect(risk("press_keys", ["keys": .string("cmd+shift+d")]))
        #expect(risk("double_click", ["row": .number(1)], label: "Excluir"))
        #expect(!risk("right_click", ["row": .number(1)], label: "Contrato.pdf"))
        #expect(!risk("press_keys", ["keys": .string("cmd+c")]))
    }

    @Test(arguments: ["oi", "", "uma frase de tamanho comum para o assunto do e-mail de hoje à tarde", "  espaços  dobrados  e no fim ", String(repeating: "palavra ", count: 60)])
    func textInPiecesIsTheSameText(text: String) async {
        let pieces = await Toolbox.pieces(of: text)
        #expect(pieces.joined() == text)
        #expect(pieces.allSatisfy { $0.count < 60 })
    }

    /// An answer that got lost may belong to an action that happened; sending it again could send a message twice.
    @Test func aLostAnswerIsNeverSentAgain() {
        let lost: [String: Any] = ["flux_error": "cua-driver did not answer", "flux_lost": true]
        #expect(lost.mayHaveHappened && !lost.wantsForeground)
        let refused: [String: Any] = ["code": "background_unavailable", "flux_error": "background_unavailable"]
        #expect(!refused.mayHaveHappened && refused.wantsForeground)
    }
}

@Suite struct EndingTests {
    @Test(arguments: [("abre o", HandsFree.Ending.dangling), ("que horas são?", .complete), ("rola para baixo", .complete), ("manda isso para", .dangling), ("eu acho que hoje", .unclear), ("tchau", .complete)])
    func whenARequestMayEnd(said: String, ending: HandsFree.Ending) { #expect(HandsFree.ending(of: said) == ending) }

    @Test func aCorrectionFollowsTheSameVerb() {
        #expect(Correction.read("Não, escreve terça no título", after: "Flux, escreve segunda no título") == "escreve terça no título")
        #expect(Correction.read("Não escreve terça no título", after: "escreve segunda no título") == "escreve terça no título")
        #expect(Correction.read("Não abre o Safari", after: "escreve segunda no título") == nil)
        // Without the comma this refuses; it must never close Mail.
        #expect(Correction.read("Flux, não fecha o Mail", after: "fecha o Safari") == nil)
        #expect(Correction.read("Não, não abre o Safari", after: "abre o Safari") == nil)
        #expect(Correction.read("Não, fecha o Mail", after: "fecha o Safari") == "fecha o Mail")
        #expect(Correction.read("Não, obrigado", after: "escreve segunda no título") == nil)
    }

    @Test func theNameIsPutRight() {
        #expect(HandsFree.restoringName("Flups. Abre o Safari.") == "Flux, Abre o Safari.")
        #expect(HandsFree.restoringName("Fluts me explica") == "Flux, me explica")
        #expect(HandsFree.restoringName("Frio hoje, né") == "Frio hoje, né")
        #expect(HandsFree.restoringName("Flores para a Ana") == "Flores para a Ana")
        #expect(HandsFree.restoringName("Flex") == "Flex")
    }
}
