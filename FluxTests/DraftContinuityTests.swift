import Testing
import Foundation
@testable import Flux

@Suite struct DraftContinuityTests {
    static let draft = "Beleza, levo ele às 10"

    @Test(arguments: [
        ("Não, troca 10 por 11.", "Beleza, levo ele às 11"), ("Na verdade, coloca 11 no lugar de 10", "Beleza, levo ele às 11"),
        ("não, na verdade troca 10 por 11", "Beleza, levo ele às 11"), ("não na verdade troca 10 por 11", "Beleza, levo ele às 11"),
        ("Flux, não, muda 10 pra 11", "Beleza, levo ele às 11"), ("Quer dizer, corrige 10 para 11", "Beleza, levo ele às 11"),
        ("Em vez de 10, coloca 11", "Beleza, levo ele às 11"), ("põe fechado em vez de beleza", "fechado, levo ele às 10"),
        ("troca o 10 pelo 11", "Beleza, levo ele às 11"), ("Não, troca “levo ele” por “busco ele”", "Beleza, busco ele às 10"),
        ("Não, tira o beleza", "levo ele às 10"), ("Na verdade, apaga a última palavra", "Beleza, levo ele às"),
        ("Não, escreve pra ela beleza levo ele às 11", "Beleza levo ele às 11"), ("Na verdade escreve pra ela que eu não vou", "Eu não vou"),
        ("Não, escreve pra ela você vem hoje?", "Você vem hoje?"), ("Não, escreve fechado às 11", "Fechado às 11"),
    ])
    func aCorrectionChangesOnlyWhatWasSaid(said: String, becomes: String) {
        #expect(ChatContext.Edit.read(said)?.applying(to: Self.draft) == becomes)
    }

    /// What is said to Flux at the end is never written in the message.
    @Test(arguments: ["Troca 10 por 11 e envia", "Troca 10 por 11, e manda.", "Troca 10 por 11, por favor.", "Troca 10 por 11 na mensagem", "Não, troca 10 por 11 no rascunho, por favor, e envia."])
    func ordersStayOutOfTheWords(said: String) {
        #expect(ChatContext.Edit.read(said)?.applying(to: Self.draft) == "Beleza, levo ele às 11")
    }

    @Test(arguments: ["Muda o volume para 30", "troca a aba para 2", "Não troca 10 por 11", "Não, não troca 10 por 11", "Na verdade não apaga o beleza", "Troca 10 por 11?", "Não escreve pra ela que eu vou", "Não, escreve pra Bia que eu não vou",
                      "Não, obrigado", "Não, abre o Safari", "Escreve pra ela vou de ônibus em vez de carro"])
    func refusalsAndOtherOrdersAreNotEdits(said: String) { #expect(ChatContext.Edit.read(said) == nil) }

    @Test func anUnclearPlaceLeavesTheDraftAlone() {
        func edit(_ said: String, _ draft: String) -> String? { ChatContext.Edit.read(said)?.applying(to: draft) }
        #expect(edit("troca 10 por 11", "Das 10 às 10") == nil)
        #expect(edit("troca 10 por 11", "São 100") == nil)
        #expect(edit("troca 12 por 11", Self.draft) == nil)
        // Two ways to split it: changed when only one is in the draft, left alone when both are.
        #expect(edit("troca 10 por 12 por 1 noite", "Mesa 10") == "Mesa 12 por 1 noite")
        #expect(edit("troca passo por lá por vou aí", "Eu passo por lá hoje") == nil)
        #expect(edit("troca a por b por c", "a por b") == nil)
        #expect(edit("troca levo pra escola por busco em casa", "Eu levo pra escola") == "Eu busco em casa")
    }

    @Test func articlesFollowTheNames() {
        func edit(_ said: String, _ draft: String) -> String? { ChatContext.Edit.read(said)?.applying(to: draft) }
        #expect(edit("troca o Pedro pela Ana", "Hoje o Pedro vem") == "Hoje a Ana vem")
        #expect(edit("coloca a Bia no lugar da Ana", "Posso levar a Ana lá?") == "Posso levar a Bia lá?")
        #expect(edit("coloca a Bia no lugar de Ana", "Posso levar a Ana lá?") == "Posso levar a Bia lá?")
        #expect(edit("coloca Bia no lugar de Ana", "Posso levar a Ana lá?") == "Posso levar a Bia lá?")
        #expect(edit("troca Pedro pela Ana", "Pedro vem") == "Ana vem")
    }

    @Test(arguments: [
        ("escreve pra ela beleza levo ele às 10", "Beleza levo ele às 10", false),
        ("Escreve pra ela beleza, levo ele às 10.", "Beleza, levo ele às 10.", false),
        ("escreve pra ela beleza acho que levo ele às 10", "Beleza acho que levo ele às 10", false),
        ("escreve pra ela beleza levo ele pra escola", "Beleza levo ele pra escola", false),
        ("escreve uma mensagem pra ele tudo bem, chego já", "Tudo bem, chego já", false),
        ("escreve pra ela: o João vai também", "O João vai também", false),
        ("escreve pra ela beleza levo ele às 10 e envia", "Beleza levo ele às 10", true),
        ("manda pra ela que levo ele às 10", "Levo ele às 10", true),
        ("escreve pra ela te vi no WhatsApp", "Te vi no WhatsApp", false),
        ("escreve pra ela perguntando que horas ele sai e envia", "Que horas ele sai?", true),
    ] as [(String, String, Bool)])
    func aPronounIsTheOpenConversationAndTheRestIsTheMessage(said: String, text: String, sends: Bool) {
        #expect(Dictated.app(in: said) == nil)
        #expect(Dictated.read(said) == Dictated(to: nil, text: text, sends: sends))
    }

    /// Without a "que" these may be things to send or texts to make up. Nothing is written literally or sent from them.
    @Test(arguments: ["manda pra ela duas fotos", "manda pra ela beleza, levo ele às 10", "escreve pra ela uma mensagem de parabéns", "escreve pra ela um resumo da reunião", "escreve pra ela o que eu te pedi",
                      "escreve pra ela", "escreve pra ela em inglês", "escreve pra ela beleza e clica em anexar", "escreve pra Ana levo ele pra escola"])
    func whatIsNotSurelyTheMessageIsLeftToInterpret(said: String) { #expect(Dictated.read(said) == nil) }

    @Test func theAppNameStillComesOutBeforeTheMessage() {
        let scoped = Dictated.app(in: "escreve pra ela no WhatsApp beleza levo ele às 10")
        #expect(scoped?.name == "WhatsApp" && Dictated.read(scoped?.rest ?? "")?.text == "Beleza levo ele às 10")
    }

    @Test func aMessageAlreadyInTheConversationIsSeen() {
        let body = "Chego às 10"
        let field = Screen.Control(row: 1, role: "TextArea", label: "Compor mensagem", value: body)
        var chat = Screen(controls: [field])
        #expect(chat.copies(of: body) == 0)
        chat.controls.append(.init(row: 2, role: "StaticText", label: "Sua mensagem, Chego às 10, 10:02"))
        #expect(chat.copies(of: body) == 1 && chat.copies(of: " ") == 0)
    }
}
