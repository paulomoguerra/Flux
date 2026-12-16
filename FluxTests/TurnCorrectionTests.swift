import Foundation
import Testing
@testable import Flux

private func read(_ text: String, after previous: String = "abre o Safari", age: TimeInterval = 2) -> String? {
    TurnCorrection.read(text, previous: previous, age: age)
}

@Suite struct TurnCorrectionTests {
    @Test(arguments: [
        ("não, na verdade abre o Brave", "abre o Brave"), ("Não na verdade abre o Brave.", "abre o Brave"), ("Flux, não, abre o Brave", "abre o Brave"),
        ("Não, não, abre o Brave", "abre o Brave"), ("Na verdade, abre a Calculadora por favor", "abre a Calculadora"), ("quis dizer abre o Brave", "abre o Brave"),
        ("Opa, quis dizer abrir o Brave", "abrir o Brave"), ("não, era pra abrir o Brave", "abrir o Brave"), ("ou melhor, fecha o Mail", "fecha o Mail"),
        ("errado, volta", "volta"), ("não, pesquisa pão de açúcar no Google", "pesquisa pão de açúcar no Google"), ("não, aumenta o volume", "aumenta o volume"),
        ("não, abre o Brave e o Notas", "abre o Brave e o Notas"), ("não, abre o Brave e rola pra baixo", "abre o Brave e rola pra baixo"),
        ("No, actually open Brave", "open Brave"), ("no actually open Brave", "open Brave"), ("I meant to open Brave", "open Brave"), ("wait, no, open the calculator please", "open the calculator"),
    ])
    func aWholeOrderTakesThePlaceOfTheOneBefore(said: String, order: String) { #expect(read(said) == order) }

    @Test(arguments: [
        ("não, o WhatsApp", "abre o Safari", "abre o WhatsApp"), ("quer dizer, o Brave", "Flux, abre o Safari", "abre o Brave"), ("quis dizer Brave", "abre o Safari", "abre Brave"),
        ("não, a calculadora", "pode abrir as Notas", "abrir a calculadora"), ("não, o Google Chrome", "abre o Safari", "abre o Google Chrome"),
        ("no, the calculator", "open Safari", "open the calculator"), ("I meant Brave", "open Safari", "open Brave"),
    ])
    func aNameKeepsTheVerbThatOpens(said: String, previous: String, order: String) { #expect(read(said, after: previous) == order) }

    @Test(arguments: [
        ("não, pra cima", "rola pra baixo", "rola pra cima"), ("não, é pra cima", "desce a página", "rola pra cima"), ("quis dizer para baixo", "sobe a página", "rola para baixo"),
        ("não, um pouco pra cima", "rola", "rola um pouco pra cima"), ("no, up", "scroll down", "scroll up"), ("não, sobe", "rola pra baixo", "sobe"),
        // The recognizer dropped the comma; refusing a direction nobody asked for makes no sense, so it is a correction.
        ("não pra cima", "rola pra baixo", "rola pra cima"),
    ])
    func aDirectionTurnsTheScroll(said: String, previous: String, order: String) { #expect(read(said, after: previous) == order) }

    @Test(arguments: [
        ("não, pra cima", "abre o Safari"), ("não, pra cima", "aumenta o volume"), ("não, sobe", "sobe o volume"), ("não, desce mais", "aumenta o volume"),
        ("não pra cima", "rola pra cima"), ("não, pra cima", "rola pra cima"), ("não, pra cima", "abre o Brave e rola pra baixo"),
        ("não, o Brave", "fecha o Safari"), ("não, o Murilo", "manda pra Ana que eu cheguei"), ("não, o Brave", "abre o Safari e o Notas"), ("não, o Brave", "que horas são"),
        ("não, o segundo", "clica no primeiro"),
    ])
    func aFragmentWithoutASafeVerbBeforeIsNothing(said: String, previous: String) { #expect(read(said, after: previous) == nil) }

    @Test(arguments: [
        "não abre o Brave", "Flux, não abre o Brave", "não, não abre o Brave", "na verdade não abre o Brave", "não quero que tu abra o Brave", "não, abre o Brave não",
        "não", "não, obrigado", "não, para", "na verdade cancela", "no, stop", "no, don't open Brave", "don't open Brave",
    ])
    func aRefusalOrAStopIsNotACorrection(said: String) { #expect(read(said) == nil) }

    @Test(arguments: [
        "não, abre o Brave?", "na verdade, o que é o Brave", "quer dizer que abre o Brave", "não, qual é o Brave", "actually what is Brave", "não, abre o Brave ou o Safari", "não, abre o Brave né",
    ])
    func aQuestionIsNotACorrection(said: String) { #expect(read(said) == nil) }

    @Test(arguments: [
        "não, na verdade manda oi pra Ana", "não, clica em Salvar", "não, apaga o arquivo", "não, abre o WhatsApp e manda oi pra Ana", "não, abre o WhatsApp manda oi pra Ana",
        "não, abre o Brave e liga pro Murilo", "não, escreve terça no título", "actually send it", "no, open Mail and send it", "no, click Buy", "não, sobe o arquivo",
    ])
    func whatCannotBeTakenBackIsNeverGiven(said: String) { #expect(read(said) == nil) }

    @Test(arguments: [
        "não, abre isso", "não, abre a outra", "no, close it", "não, abre o", "não, abre", "não, vai embora", "não, o contrário", "não, a gente vai depois", "não, o telefone tocou",
        "quis dizer amanhã", "na verdade eu abri o Brave ontem", "na verdade abri o Brave ontem", "não, abre o Brave que eu baixei",
    ])
    func whatIsVagueIsNothing(said: String) { #expect(read(said) == nil) }

    @Test(arguments: [
        // No marker, a marker in the middle, and "no" as the Portuguese place.
        "abre o Brave", "abre o Brave, na verdade o Notas", "a Ana disse não, na verdade abre o Brave", "no Brave abre uma aba", "no WhatsApp, abre a conversa com a Ana",
        // They also greet, hold and add.
        "opa, abre o Brave", "espera, abre o Brave", "aliás, abre o Brave", "",
    ])
    func aSentenceThatDoesNotOpenByCorrectingIsNothing(said: String) { #expect(read(said) == nil) }

    @Test(arguments: ["escreve uma mensagem pra Ana", "manda pra Ana", "abre o WhatsApp e responde o Murilo", "digita", "write an email to Ana", "tell Ana I'm late"])
    func aNoInsideAMessageIsNotACorrection(previous: String) {
        #expect(read("não, abre o portão pra mim", after: previous) == nil)
        #expect(read("não, na verdade abre o Brave", after: previous) == nil)
        #expect(read("no, actually open Brave", after: previous) == nil)
    }

    @Test func onlyWithinItsTime() {
        let said = "não, na verdade abre o Brave"
        #expect(read(said, age: 0) == "abre o Brave")
        #expect(read(said, age: TurnCorrection.window) == "abre o Brave")
        for age in [TurnCorrection.window + 0.01, -0.01, .infinity, .nan] { #expect(read(said, age: age) == nil) }
    }

    @Test func onlyWithAnOrderBeforeThatIsNotTheSame() {
        #expect(read("não, abre o Brave", after: "") == nil)
        #expect(read("não, abre o Brave", after: "Flux") == nil)
        #expect(read("não, abre o Brave", after: "Flux, abre o Brave.") == nil)
    }
}
