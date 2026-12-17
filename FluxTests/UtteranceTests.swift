import Testing
@testable import Flux

@MainActor
struct UtteranceTests {
    @Test(arguments: ["semana que vem eu preciso enviar aquele relatório", "acho que depois eu anexo a foto", "a Ana falou pra eu clicar em Descartar rascunho, mas nem vou",
                      "no vídeo ele diz assim: abre o navegador e clica em Enviar", "ontem eu cliquei em Descartar rascunho sem querer e perdi tudo", "filho, fecha a porta do quarto por favor",
                      "amor, apaga a luz aí antes de sair", "caraca, esse café tá muito quente", "não é que funcionou mesmo", "vou apagar isso mais tarde", "eu quase cliquei em Enviar",
                      "meu chefe pediu para eu mandar o contrato", "depois eu abro o Safari", "hahaha que doideira"])
    func talkIsNeverAnOrder(said: String) { #expect(Utterance.read(said) == .talk) }

    @Test(arguments: ["qual a diferença entre Salvar e Anexar aqui?", "o que acontece se eu apertar Enviar agora?", "tu acha que Orçamento é um nome bom ou tá seco demais?", "por que você clicou em Enviar?",
                      "como eu apago uma conversa?", "quando eu clico em Enviar o que acontece", "se fosse teu, tu mandava assim mesmo?"])
    func questionsAreOnlyAnswered(said: String) { #expect(Utterance.read(said) == .question) }

    @Test(arguments: [("consegue tocar no Anexar aí?", "toca no Anexar"), ("queria que você escrevesse Reunião no título", "escreve Reunião no título"), ("dá pra apertar o Anexar pra mim?", "aperta o Anexar"),
                      ("me leva lá nos Enviados", "vai para Enviados"), ("eu preciso que o título fique Orçamento", "troca título por Orçamento"), ("pode abrir o Safari?", "abre o Safari"),
                      ("abre o Safari", "abre o Safari"), ("tô com fome, abre o iFood", "abre o iFood"), ("nossa, fecha essa aba", "fecha essa aba"), ("quero que tu feche o Notas", "feche o Notas")])
    func politenessIsTakenOff(said: String, order: String) { #expect(Utterance.read(said) == .order(order)) }

    /// Found by review: each of these was cut short, silenced, or pressed something.
    @Test(arguments: [("avisa a Ana que eu já tô aí", "avisa a Ana que eu já tô aí"), ("manda pra Ana: você vem hoje?", "manda pra Ana: você vem hoje?"), ("pode avisar a Ana que eu já tô aí", "avisa a Ana que eu já tô aí"),
                      ("tô com pressa, escreve 3.5 no título", "escreve 3.5 no título"), ("O Murilo mandou mensagem, abre o WhatsApp", "abre o WhatsApp"),
                      ("Eu quero que você abra o Safari e depois o Spotify", "abra o Safari e depois o Spotify"), ("Depois manda pra Ana que eu cheguei", "Depois manda pra Ana que eu cheguei"),
                      ("Vou gravar um vídeo então fecha o Spotify", "fecha o Spotify"), ("Vou te pedir um favor: abre o Safari", "abre o Safari"), ("Nossa, que música alta, abaixa o volume", "abaixa o volume"),
                      ("No texto acha a palavra contrato", "No texto acha a palavra contrato"), ("pode apagar o que tá em Cidade e escrever Belém?", "apaga o que tá em Cidade e escrever Belém"),
                      ("pode limpar o campo Busca?", "limpa o campo Busca"), ("abre o Safari?", "abre o Safari?")])
    func ordersKeepEveryWord(said: String, order: String) {
        let kind = Utterance.read(said)
        #expect(kind == .order(order) || kind == .unsure && said == order, "\(kind)")
    }

    @Test(arguments: ["Vai chover hoje?", "Entre o iPhone e o Galaxy, qual é melhor?", "É perigoso tomar café à noite?", "Vale a pena trocar de celular?", "Is it raining?", "o que você acha desse texto", "consegue ver a tela?"])
    func questionsNeverBecomeOrders(said: String) { #expect(Utterance.read(said) == .question) }

    @Test func eachPartOfAMixedRequestCounts() {
        #expect(Utterance.hasOrderAfterQuestion("Que horas são? Abre o Spotify."))
        #expect(!Utterance.hasOrderAfterQuestion("Que horas são? Tô atrasado."))
        if case .order = Utterance.read("vai chover amanhã") { Issue.record("a forecast is not an order") }
        #expect(Utterance.read("vai procurar a nota") == .order("vai procurar a nota"))
    }

    @Test func theEndOfThePageNeedsNoPage() {
        func read(_ text: String) -> [QuickCommand] { QuickCommand.read(text) { _ in nil }.commands }
        #expect(read("vai pro fim") == [.scroll(.down, .edge)] && read("vai pro topo") == [.scroll(.up, .edge)])
        // "Início" is also the name of a tab.
        #expect(read("vai pro início").isEmpty)
    }

    @Test func replacingStopsWhereTheNextOrderStarts() {
        let screen = Screen(app: "Safari", title: "Cadastro", controls: [.init(row: 1, role: "TextField", label: "Nome", value: "Bia"), .init(row: 2, role: "TextField", label: "Cidade", value: "Recife"), .init(row: 3, role: "Button", label: "Salvar")])
        func parts(_ text: String) -> [String]? { screen.replacing(in: text).map { [$0.field.label, $0.text, $0.rest] } }
        #expect(parts("troca o nome por Ana e clica em Salvar") == ["Nome", "Ana", "clica em Salvar"])
        #expect(parts("apaga o que tá em Cidade e escrever Belém") == ["Cidade", "Belém", ""])
        #expect(parts("limpa o campo Cidade e clica em Salvar") == ["Cidade", "", "clica em Salvar"])
        #expect(parts("troca nome por Ana e Bia") == ["Nome", "Ana e Bia", ""])
        #expect(parts("troca de aba") == nil)
    }

    /// No everyday order may be taken for talk or for a mere question.
    @Test(arguments: everydayBattery)
    func everydayOrdersGetThrough(phrase: EverydayTests.Phrase) {
        let asksNothing = phrase.wanted.allSatisfy { if case .show = $0 { true } else { $0 == .brain || $0 == .nothing } }
        guard !asksNothing else { return }
        let kind = Utterance.read(phrase.said)
        #expect(kind != .talk && kind != .question, "\(phrase.said) → \(kind)")
    }
}
