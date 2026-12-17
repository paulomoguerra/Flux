import Foundation
import Testing
@testable import Flux

@MainActor
struct AdditionTests {
    @Test func tellsWhatBelongsToTheJobFromTheNextOrder() {
        for text in ["e coloca o título em negrito", "também põe a data", "mas não envia ainda", "não envia ainda", "sem mandar pra ninguém", "em inglês, por favor",
                     "ah, e inclui o preço", "troca o nome pra Ana", "and add the date", "don't send it yet"] {
            #expect(Addition.belongs(text), "\(text)")
        }
        for text in ["abre o Safari", "para", "que horas são?", "depois abre o Notas", "e depois fecha tudo", "próxima aba", "manda oi pra Ana", "pede pro Claude revisar", "e quanto custa?"] {
            #expect(!Addition.belongs(text), "\(text)")
        }
    }

    @Test func takingBackASendIsRecognised() {
        for text in ["mas não envia ainda", "não manda", "sem apagar nada", "don't send it yet"] { #expect(Addition.takesBack(text), "\(text)") }
        for text in ["não esquece do título", "e envia pra Bia também", "em inglês"] { #expect(!Addition.takesBack(text), "\(text)") }
    }

    @Test func wordsAddedAreHandedOverOnceAndDoNotForgetADoubt() {
        let toolbox = Toolbox()
        toolbox.startTask("escreve um bilhete")
        let code = toolbox.additionCode
        toolbox.add("e assina")
        toolbox.add("em inglês")
        #expect(toolbox.request == "escreve um bilhete")
        #expect(toolbox.takeUnheard() == "e assina em inglês")
        #expect(toolbox.takeUnheard() == nil)
        #expect(toolbox.additions.count == 2)
        #expect(toolbox.told("e assina").hasPrefix("[\(code)]"))
        toolbox.startTask("outra coisa")
        #expect(toolbox.additions.isEmpty && toolbox.additionCode != code)
    }
}

@MainActor
struct SideQuestionTests {
    @Test func onlyAPlainQuestionIsAnsweredOnTheSide() {
        for text in ["quanto falta?", "qual é a capital da Austrália?", "por que demorou tanto", "isso é normal?"] { #expect(Addition.isQuestion(text), "\(text)") }
        for text in ["Pode abrir o Safari?", "Boa, agora fecha o Safari", "Resume esse e-mail e manda pro João", "valeu", "quando terminar abre o Notas", "dá pra clicar em Salvar?"] {
            #expect(!Addition.isQuestion(text), "\(text)")
        }
    }

    @Test func aQuestionNobodyAnsweredComesBack() async {
        let toolbox = Toolbox()
        toolbox.startTask("escreve um bilhete")
        toolbox.takesAdditions = true
        toolbox.ask("quanto falta?")
        _ = await toolbox.execute("say", ["text": .string("")])
        #expect(toolbox.takeAsides() == ["quanto falta?"])
        toolbox.ask("quanto falta?")
        let blocked = await toolbox.execute("say", ["text": .string("Enviei a mensagem.")])
        #expect(Toolbox.isFailure(blocked.text))
        _ = await toolbox.execute("say", ["text": .string("Falta pouco.")])
        #expect(toolbox.takeAsides().isEmpty)
    }
}
