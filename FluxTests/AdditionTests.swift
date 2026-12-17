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
