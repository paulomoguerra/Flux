import Foundation
import Testing
@testable import Flux

/// The task record and its phrases, without a window, a provider or a file. Every time is fixed.
@Suite struct AgentSessionLedgerTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }

    // MARK: Phrases

    @Test func naturalPortugueseAndEnglishStatusAreRecognised() {
        for text in ["o que você está fazendo agora?", "O que voce esta fazendo?", "Flux, o que está pendente?", "como estão as tarefas",
                     "status", "o que falta fazer?", "what are you doing right now?", "what's pending", "task status"] {
            #expect(AgentCommand.parse(text) == .status, "\(text)")
        }
    }

    @Test func pauseCancelAndContinueTakeAnOptionalNumber() {
        #expect(AgentCommand.parse("pausa a tarefa") == .pause(.current))
        #expect(AgentCommand.parse("pausa a tarefa 2") == .pause(.number(2)))
        #expect(AgentCommand.parse("pause the task") == .pause(.current))
        #expect(AgentCommand.parse("Cancela essa tarefa.") == .cancel(.current))
        #expect(AgentCommand.parse("cancel task 3") == .cancel(.number(3)))
        #expect(AgentCommand.parse("continua") == .resume(.current))
        #expect(AgentCommand.parse("continua a tarefa 2") == .resume(.number(2)))
        #expect(AgentCommand.parse("continua a 2") == .resume(.number(2)))
        #expect(AgentCommand.parse("continue the task") == .resume(.current))
        #expect(AgentCommand.parse("continua de onde parou") == .resume(.current))
        #expect(AgentCommand.parse("Flux, continua!") == .resume(.current))
    }

    @Test func newConversationAndClearingAreWholePhrasesOnly() {
        #expect(AgentCommand.parse("nova conversa") == .newConversation)
        #expect(AgentCommand.parse("Começa uma nova conversa") == .newConversation)
        #expect(AgentCommand.parse("new conversation") == .newConversation)
        #expect(AgentCommand.parse("limpa as tarefas") == .clearTasks)
        #expect(AgentCommand.parse("clear the tasks") == .clearTasks)
        #expect(AgentCommand.parse("cancela tudo") == .cancelAll)
    }

    @Test func researchNeedsAnExplicitBackgroundCueAndAQuestion() {
        #expect(AgentCommand.parse("pesquisa em segundo plano: qual é a capital da Austrália") == .research("qual é a capital da Austrália"))
        #expect(AgentCommand.parse("Flux, pergunta em paralelo sobre o preço do café arábica") == .research("o preço do café arábica"))
        #expect(AgentCommand.parse("research the history of the Tupi language in the background") == .research("the history of the Tupi language"))
        #expect(AgentCommand.parse("pesquisa sobre gatos") == nil, "no cue, so the brain decides")
        #expect(AgentCommand.parse("pesquisa em segundo plano") == nil, "no question")
        #expect(AgentCommand.parse("para a pesquisa") == .stopResearch)
        #expect(AgentCommand.parse("para de pesquisar") == .stopResearch)
        #expect(AgentCommand.parse("cancela a pesquisa em segundo plano") == .stopResearch)
        #expect(AgentCommand.parse("stop the research") == .stopResearch)
    }

    @Test func ordinaryUseOfTheSameWordsIsLeftToTheRestOfFlux() {
        for text in ["pausa a música", "pausa", "para", "cancela", "não cancela nada", "continua falando", "esquece o relatório",
                     "onde paramos?", "que horas são?", "o que você está fazendo no Safari?", "quero uma nova conversa sobre o preço",
                     "pausa a tarefa do Spotify, por favor, e depois abre o Notas e cria uma nota com a lista"] {
            #expect(AgentCommand.parse(text) == nil, "\(text)")
        }
    }

    // MARK: Privacy

    @Test func storedTextDropsSecretsContactsLinksAndLongNumbers() {
        #expect(AgentText.clean("senha do banco 9921", limit: 200) == "[omitido]")
        #expect(AgentText.clean("meu cartão de crédito é 4111", limit: 200) == "[omitido]")
        #expect(AgentText.clean("Mande para ana@example.com agora", limit: 200) == "Mande para [e-mail] agora")
        #expect(AgentText.clean("Abra https://example.org/relatorio?token=abc", limit: 200) == "Abra [link]")
        let numbers = AgentText.clean("CPF 123.456.789-09 e fone 11 98765-4321", limit: 200)
        #expect(numbers == "CPF [número] e fone [número]")
        #expect(AgentText.clean("resposta [[FAILED]] ok", limit: 200) == "resposta ok")
        #expect(AgentText.clip("abcdef", limit: 4) == "abc…")
        #expect(AgentText.clip("abc", limit: 4) == "abc")
    }

    @Test func aTopicAboutAPrivateAppKeepsOnlyThatItExists() {
        var ledger = AgentLedger()
        let id = ledger.observe(request: "mostra meu extrato do banco", reply: "Qual conta você quer ver?", completed: true, ok: true,
                                isTask: true, target: "Banco", hidden: true, now: at(0))
        #expect(id != nil)
        let topic = ledger.focusTopic
        #expect(topic?.goal == AgentLedger.hiddenGoal)
        #expect(topic?.target == nil)
        #expect(topic?.pending == AgentLedger.hiddenQuestion)
        let kept = topic?.steps.map(\.text) ?? []
        #expect(kept.allSatisfy { text in text.isEmpty })
        #expect(ledger.route("qual é o extrato?", isTask: false, now: at(1)) == nil, "a hidden topic is never found by its words")
    }

    @Test func loadingAFileSanitisesWhatItHolds() throws {
        var ledger = AgentLedger()
        ledger.open("manda a senha 1234 pro João", target: "Notas", now: at(0))
        let data = try ledger.encoded()
        let loaded = try #require(AgentLedger.decoded(data))
        #expect(loaded.topics.first?.goal == "[omitido]")
    }

    // MARK: Routing

    @Test func aNewTaskOpensATopicAndItsNextTurnGoesOnFromIt() {
        var ledger = AgentLedger()
        let relatorio = ledger.observe(request: "abre o relatório de vendas no Numbers", reply: "Abri o relatório.", completed: true,
                                       ok: true, isTask: true, target: "Numbers", now: at(0))
        #expect(relatorio != nil)
        #expect(ledger.topics.count == 1)
        #expect(ledger.focusTopic?.goal == "abre o relatório de vendas no Numbers")
        #expect(ledger.focusTopic?.status == .open)
        let again = ledger.observe(request: "exporta o relatório em PDF", reply: "Exportei em PDF.", completed: true, ok: true,
                                   isTask: true, target: "Numbers", now: at(1))
        #expect(again == relatorio, "the report named again goes to the same topic")
        #expect(ledger.topics.first?.steps.count == 2)
    }

    @Test func aQuestionFromFluxWaitsAndOnlyAnAnswerClearsIt() {
        var ledger = AgentLedger()
        _ = ledger.observe(request: "abre o relatório de vendas", reply: "Abri.", completed: true, ok: true, isTask: true, target: "Numbers", now: at(0))
        _ = ledger.observe(request: "exporta o relatório", reply: "Salvo. Em qual pasta você quer?", completed: true, ok: true,
                           isTask: true, target: "Numbers", now: at(1))
        #expect(ledger.focusTopic?.status == .waiting)
        #expect(ledger.focusTopic?.pending == "Em qual pasta você quer?")

        // A plain question that belongs to no task does not answer it, and does not disturb the record.
        let unrelated = ledger.observe(request: "que horas são?", reply: "São 10 horas.", completed: true, ok: true, isTask: false,
                                       target: nil, now: at(2))
        #expect(unrelated == nil)
        #expect(ledger.focusTopic?.status == .waiting)

        // The answer goes to the waiting topic, and the question is gone once Flux stops asking.
        _ = ledger.observe(request: "na pasta Documentos", reply: "Pronto, salvei em Documentos.", completed: true, ok: true,
                           isTask: false, target: "Numbers", now: at(3))
        #expect(ledger.focusTopic?.status == .open)
        #expect(ledger.focusTopic?.pending == nil)
        #expect(ledger.topics.count == 1)
    }

    @Test func aStoppedTurnNeverAnswersOrReopens() {
        var ledger = AgentLedger()
        _ = ledger.observe(request: "exporta o relatório", reply: "Em qual pasta?", completed: true, ok: true, isTask: true, target: "Numbers", now: at(0))
        let id = ledger.focus!
        ledger.pause(id, now: at(1))
        _ = ledger.observe(request: "exporta o relatório", reply: "", completed: false, ok: false, isTask: true, target: "Numbers", now: at(2))
        #expect(ledger.topic(id)?.status == .paused, "an interrupted turn does not reopen a paused topic")
        #expect(ledger.topic(id)?.pending == "Em qual pasta?", "nor does it answer the question")
        #expect(ledger.topic(id)?.steps.last?.kind == .interrupted)
    }

    @Test func correctionsGoToTheTopicJustWorkedOnOnlyWithinTheWindow() {
        var ledger = AgentLedger()
        _ = ledger.observe(request: "agenda a reunião com a Ana para as 14 horas", reply: "Marquei para as 14 horas.", completed: true,
                           ok: true, isTask: true, target: "Calendário", now: at(0))
        let attached = ledger.observe(request: "não, era 15 horas", reply: "Mudei para 15 horas.", completed: true, ok: true,
                                      isTask: false, target: "Calendário", now: at(2))
        #expect(attached != nil)
        #expect(ledger.focusTopic?.corrections == ["não, era 15 horas"])

        // Twenty minutes later the same words are not about that meeting any more.
        let late = ledger.observe(request: "não, era a semana passada", reply: "Ok.", completed: true, ok: true, isTask: false,
                                  target: nil, now: at(40))
        #expect(late == nil)
        #expect(ledger.focusTopic?.corrections.count == 1)
    }

    @Test func aTopicIsFoundAgainByItsWordsAfterAnotherTopicTookFocus() {
        var ledger = AgentLedger()
        let report = ledger.observe(request: "abre o relatório de vendas", reply: "Abri.", completed: true, ok: true, isTask: true, target: "Numbers", now: at(0))
        _ = ledger.observe(request: "procura o preço do café no Safari", reply: "Achei três preços.", completed: true, ok: true,
                           isTask: true, target: "Safari", now: at(1))
        #expect(ledger.focusTopic?.goal == "procura o preço do café no Safari")
        let back = ledger.observe(request: "volta para o relatório", reply: "Está aberto.", completed: true, ok: true, isTask: false,
                                  target: "Numbers", now: at(2))
        #expect(back == report)
        #expect(ledger.focusTopic?.id == report)
        #expect(ledger.focusTopic?.target == "Numbers", "the app of the latest step")
        #expect(ledger.topics.count == 2, "the other topic is still there")
    }

    // MARK: Commands

    @Test func pauseAndResumeKeepStepsAndRepeatNothing() {
        var ledger = AgentLedger()
        let id = ledger.open("abre o relatório", target: "Numbers", now: at(0))
        _ = ledger.observe(request: "abre o relatório", reply: "Abri o relatório.", completed: true, ok: true, isTask: false, target: "Numbers", now: at(1))
        let paused = ledger.pause(id, now: at(2))
        #expect(paused)
        #expect(ledger.topic(id)?.status == .paused)
        let stepsBefore = ledger.topic(id)?.steps
        let resumed = ledger.resume(id, now: at(3))
        #expect(resumed)
        #expect(ledger.topic(id)?.status == .open)
        #expect(ledger.topic(id)?.steps == stepsBefore, "resuming never replays a step")
        #expect(ledger.focus == id)
    }

    @Test func cancelRemovesOnlyThatTopicAndNewConversationClosesAll() {
        var ledger = AgentLedger()
        let first = ledger.open("abre o relatório", target: nil, now: at(0))
        let second = ledger.open("procura o preço do café", target: nil, now: at(1))
        let cancelled = ledger.cancel(first)
        #expect(cancelled)
        #expect(ledger.topic(first) == nil)
        #expect(ledger.topic(second) != nil)
        let closed = ledger.newConversation()
        #expect(closed == 1)
        #expect(ledger.topics.isEmpty)
        #expect(ledger.focus == nil)
        #expect(ledger.closedCount == 2)
    }

    @Test func forgetRemovesTheTopicsThatNameTheWords() {
        var ledger = AgentLedger()
        _ = ledger.open("abre o relatório de vendas", target: nil, now: at(0))
        _ = ledger.open("procura o preço do café", target: nil, now: at(1))
        let forgotten = ledger.forget(about: "o relatório")
        #expect(forgotten == 1)
        #expect(ledger.topics.count == 1)
        let nothing = ledger.forget(about: "dinossauros")
        #expect(nothing == 0)
    }

    @Test func restartPausesEverythingAndMarksIt() {
        var ledger = AgentLedger()
        let id = ledger.open("abre o relatório", target: "Numbers", now: at(0))
        _ = ledger.observe(request: "exporta o relatório", reply: "Em qual pasta?", completed: true, ok: true, isTask: true, target: "Numbers", now: at(1))
        let beforeSteps = ledger.topic(id)?.steps
        ledger.restoreAfterRestart()
        #expect(ledger.topic(id)?.status == .paused)
        #expect(ledger.topic(id)?.restored == true)
        #expect(ledger.topic(id)?.pending == "Em qual pasta?", "the question is still unanswered, and still not repeated")
        #expect(ledger.topic(id)?.steps == beforeSteps)
    }

    // MARK: Bounds and lifetime

    @Test func everythingKeptHasABound() {
        var ledger = AgentLedger()
        // Each request shares no word with the others, so each one is a task of its own.
        let names = ["relatorio", "planilha", "calculadora", "mapa", "video", "musica", "cafe", "chuva", "bolo", "trem", "foto"]
        for (index, name) in names.enumerated() {
            _ = ledger.observe(request: name, reply: "Feito \(index).", completed: true, ok: true, isTask: true, target: "App", now: at(Double(index)))
        }
        #expect(ledger.topics.count == AgentLedger.maxTopics)
        #expect(ledger.closedCount == names.count - AgentLedger.maxTopics)

        var focused = AgentLedger()
        let id = focused.open("arquivo principal", target: nil, now: at(0))
        for index in 0..<12 {
            _ = focused.observe(request: "arquivo principal passo \(index)", reply: "Passo \(index).", completed: true, ok: true, isTask: false,
                                target: nil, now: at(Double(index) + 1))
        }
        #expect(focused.topic(id)?.steps.count == AgentLedger.maxSteps)
        for index in 0..<7 {
            _ = focused.observe(request: "não, era \(index) arquivo principal", reply: "Ok \(index).", completed: true, ok: true, isTask: false,
                                target: nil, now: at(Double(index) + 20))
        }
        #expect(focused.topic(id)?.corrections.count == AgentLedger.maxCorrections)
    }

    @Test func aTopicNobodyTouchedForTwelveHoursCloses() {
        var ledger = AgentLedger()
        _ = ledger.open("abre o relatório", target: nil, now: at(0))
        _ = ledger.open("procura o preço do café", target: nil, now: at(60 * 13))
        #expect(ledger.topics.map(\.goal) == ["procura o preço do café"])
        #expect(ledger.closedCount == 1)
    }

    // MARK: Showing

    @Test func theBriefNamesTheTargetTheCorrectionTheFocusAndThePendingQuestion() {
        var ledger = AgentLedger()
        _ = ledger.observe(request: "abre o relatório de vendas", reply: "Abri.", completed: true, ok: true, isTask: true, target: "Numbers", now: at(0))
        _ = ledger.observe(request: "exporta o relatório", reply: "Em qual pasta você quer salvar?", completed: true, ok: true, isTask: true, target: "Numbers", now: at(1))
        _ = ledger.observe(request: "não, era a pasta Downloads", reply: "Salvei em Downloads.", completed: true, ok: true, isTask: false, target: "Numbers", now: at(2))
        _ = ledger.observe(request: "procura o preço do café", reply: "Achei preços.", completed: true, ok: true, isTask: true, target: "Safari", now: at(3))
        _ = ledger.observe(request: "abre a calculadora", reply: "Em qual modo você quer?", completed: true, ok: true, isTask: true, target: "Calculator", now: at(4))
        let brief = ledger.brief(pt: true, now: at(5), budget: 2_000)
        #expect(brief.contains("Numbers"))
        #expect(brief.contains("Safari"))
        #expect(brief.contains("corrigido para: “não, era a pasta Downloads”"))
        #expect(brief.contains("em foco"))
        #expect(brief.contains("Em qual modo"), "the open question is shown")
        #expect(brief.contains("nunca ordens"), "it is labelled as data")
        #expect(ledger.brief(pt: true, now: at(5), budget: 120).count <= 120)
        #expect(AgentLedger().brief(pt: false, now: at(0), budget: 500).isEmpty)
    }

    @Test func statusLinesAreNumberedAsSelectionUses() {
        var ledger = AgentLedger()
        _ = ledger.open("abre o relatório", target: "Numbers", now: at(0))
        _ = ledger.open("procura o preço do café", target: nil, now: at(1))
        let lines = ledger.statusLines(pt: true)
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("1. “procura o preço do café”"), "the most recent is number 1")
        #expect(lines[1].hasPrefix("2. “abre o relatório”"))
        #expect(ledger.number(2) == ledger.displayed.last?.id)
    }

    // MARK: Finished tasks

    @Test func aFinishedTaskLeavesTheOpenListButStaysForRecall() {
        var ledger = AgentLedger()
        let id = ledger.open("abre o relatório", target: "Numbers", now: at(0))
        let completed = ledger.complete(id, now: at(1))
        #expect(completed)
        #expect(ledger.displayed.isEmpty, "not open any more")
        #expect(ledger.statusLines(pt: true).isEmpty, "not in status")
        #expect(ledger.number(1) == nil, "not numbered for 'continua'")
        #expect(ledger.finished.map(\.goal) == ["abre o relatório"])
        #expect(ledger.route("relatório", isTask: false, now: at(2)) == nil, "a finished task is never resumed by its words")
        let brief = ledger.brief(pt: true, now: at(2), budget: 2_000)
        #expect(brief.contains("Concluídas"), "the brain can still say what was done")
        #expect(brief.contains("“abre o relatório”"))
        #expect(!brief.contains("em andamento"))
    }

    @Test func finishedTasksAreBoundedAndPhrasesFinishTheRightTask() {
        var ledger = AgentLedger()
        for index in 0..<7 {
            let id = ledger.open("tarefa \(index)", target: nil, now: at(Double(index)))
            let done = ledger.complete(id, now: at(Double(index) + 0.5))
            #expect(done)
        }
        #expect(ledger.finished.count == AgentLedger.maxFinished)
        #expect(AgentCommand.parse("terminei a tarefa") == .complete(.current))
        #expect(AgentCommand.parse("concluí a tarefa 2") == .complete(.number(2)))
        #expect(AgentCommand.parse("task done") == .complete(.current))
        #expect(AgentCommand.parse("done with the task") == .complete(.current))
        #expect(AgentCommand.parse("a tarefa terminou cedo") == nil, "a remark about a task is not the phrase")
    }

    @Test func aCorrectionAboutAPrivateAppIsNotKept() {
        var ledger = AgentLedger()
        _ = ledger.observe(request: "mostra o extrato", reply: "Qual mês?", completed: true, ok: true, isTask: true, target: "Banco",
                           hidden: true, now: at(0))
        _ = ledger.observe(request: "não, era março", reply: "Ok.", completed: true, ok: true, isTask: false, target: nil, hidden: true, now: at(1))
        #expect(ledger.focusTopic?.corrections.isEmpty == true)
    }
}
