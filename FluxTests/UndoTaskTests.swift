import Foundation
import Testing
@testable import Flux

@MainActor
struct UndoTaskTests {
    @Test func tellsTheWholeTaskFromOneStep() {
        for text in ["desfaz tudo", "Flux, desfaz tudo que você fez.", "desfaz o que você fez", "desfaz a última tarefa", "volta tudo como estava", "undo everything", "undo the last task"] {
            #expect(UndoLog.isAsked(text), "\(text)")
        }
        for text in ["desfaz", "desfaz isso", "undo", "não desfaz tudo", "desfaz tudo no Photoshop", "volta", "como eu desfaço tudo?"] {
            #expect(!UndoLog.isAsked(text), "\(text)")
        }
    }

    @Test func onlyTheWordsFluxWroteGoAway() {
        #expect(UndoLog.rest(of: "Comprar pão", typed: "Comprar pão", before: "", replaced: false) == "")
        #expect(UndoLog.rest(of: "Lista: pão", typed: "pão", before: "Lista: ", replaced: false) == "Lista: ")
        // Written by the user afterwards: that part stays.
        #expect(UndoLog.rest(of: "Lista: pão e leite", typed: "pão", before: "Lista: ", replaced: false) == "Lista:  e leite")
        #expect(UndoLog.rest(of: "novo", typed: "novo", before: "antigo", replaced: true) == "antigo")
        #expect(UndoLog.rest(of: "", typed: "", before: "antigo", replaced: true) == "antigo")
        #expect(UndoLog.rest(of: "novo e mais", typed: "novo", before: "antigo", replaced: true) == nil)
        #expect(UndoLog.rest(of: "pão e pão", typed: "pão", before: nil, replaced: false) == nil)
        #expect(UndoLog.rest(of: "outra coisa", typed: "pão", before: "", replaced: false) == nil)
    }

    @Test func aQuestionInBetweenKeepsTheTaskBefore() {
        var log = UndoLog()
        log.begin("aumenta o volume")
        func sound(_ level: Int) -> Toolbox.Sound { .init(level: level, muted: false) }
        log.record(.volume(before: sound(30), after: sound(42)))
        log.record(.volume(before: sound(42), after: sound(54)))
        log.begin("que horas são?")
        log.record(.cameFrom(pid: 1, name: "Notas"))
        log.begin("desfaz tudo")
        let taken = log.take()
        #expect(taken?.request == "aumenta o volume" && taken?.changes == [.volume(before: sound(30), after: sound(54))])
        #expect(log.take() == nil)
    }

    @Test func aTaskStoppedBeforeItChangedAnythingLeavesTheOneBeforeAlone() {
        var log = UndoLog()
        log.begin("abre o Notas")
        log.record(.opened(pid: 1, name: "Notas"))
        log.begin("escreve um bilhete")
        log.begin("desfaz tudo")
        #expect(log.take(stopped: true) == nil)
        #expect(log.take()?.request == "abre o Notas")
        log.begin("escreve um bilhete")
        log.record(.pressed("“Novo”"))
        log.begin("desfaz tudo")
        #expect(log.take(stopped: true)?.request == "escreve um bilhete")
    }

    @Test func closesOnlyThePageItOpened() throws {
        func url(_ text: String) throws -> URL { try #require(URL(string: text)) }
        #expect(Toolbox.samePage(try url("https://youtube.com"), try url("https://www.youtube.com/")))
        #expect(Toolbox.samePage(try url("https://exemplo.com/a"), try url("https://exemplo.com/a/?x=1")))
        #expect(!Toolbox.samePage(try url("https://exemplo.com/a"), try url("https://exemplo.com/b")))
        #expect(!Toolbox.samePage(try url("https://exemplo.com"), try url("https://outro.com")))
        #expect(!Toolbox.samePage(try url("https://exemplo.com"), try url("https://exemplo.com/conta")))
        #expect(Toolbox.samePage(try url("https://g.com/search?q=A"), try url("https://www.g.com/search?q=A&sei=1")))
        #expect(!Toolbox.samePage(try url("https://g.com/search?q=A"), try url("https://g.com/search?q=B")))
    }

    @Test func saysWhatStayed() {
        var report = UndoLog.Report()
        #expect(report.text(pt: true) == "Não consegui desfazer nada dessa tarefa.")
        report.undone = ["tirei o texto no Notas", "voltei para o Safari"]
        report.pressed = ["“Enviar”"]
        #expect(report.text(pt: true) == "Desfiz: tirei o texto no Notas e voltei para o Safari. Isto eu não sei desfazer: “Enviar”.")
    }
}
