import Foundation
import Testing
@testable import Flux

/// Task capture at the real callsites, and the research and question cases from the QA logs. A task is opened from what the request
/// is and from what Flux answers, never from a list of order verbs. A finished research is never a task and never takes focus.
@MainActor
@Suite struct AgentSessionCaptureTests {
    final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    final class Flags {
        var holding = true
    }

    private func makeSession(_ flags: Flags, _ clock: Clock, file: URL, research: @escaping (String, Lang) async throws -> String = { _, _ in "" }) -> AgentSession {
        AgentSession(file: file, allowsSaving: { flags.holding }, holding: { flags.holding }, clock: { clock.now }, research: research)
    }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("agent-capture-\(UUID().uuidString).json")
    }

    private let planning = "Planeje um relatório sobre o projeto fictício Horizonte. Antes de começar, pergunte qual é o mês. Não crie nenhum arquivo."

    // MARK: The rule that decides what opens a task

    @Test func anOrderOpensATaskWithoutAnyVerbList() {
        #expect(AgentSession.opensTask(planning, kind: .unsure, smallTalk: false))
        #expect(AgentSession.opensTask("abre a calculadora", kind: .order("abre a calculadora"), smallTalk: false))
    }

    @Test func aQuestionOrARemarkOrSmallTalkDoesNotOpenATask() {
        #expect(!AgentSession.opensTask("Qual o triplo de onze?", kind: .question, smallTalk: false))
        #expect(!AgentSession.opensTask("estou cansado de trabalhar tanto hoje", kind: .talk, smallTalk: false))
        #expect(!AgentSession.opensTask("obrigado", kind: .unsure, smallTalk: true))
        #expect(!AgentSession.opensTask("qual é a capital da Islândia e o que mais?", kind: .unsure, smallTalk: false), "a question with a '?' is not a task by its wording")
    }

    // MARK: The clarification that was lost

    @Test func aClarifyingQuestionOpensThePendingTaskEvenWhenTheClassifierSaysNo() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        // The request reads as no task to the classifier, but Flux answers with the question it needs: the task is open and waiting.
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        #expect(session.ledger.topics.count == 1)
        #expect(session.ledger.focusTopic?.status == .waiting)
        #expect(session.ledger.focusTopic?.pending == "Qual é o mês?")
        #expect(session.command("o que está pendente?", pt: true, working: nil).map { outcome -> Bool in
            if case .answer(let text, _) = outcome { return text.contains("Horizonte") && text.contains("Qual é o mês?") }
            return false
        } == true, "status names the task and the question")
    }

    @Test func aRemarkThatDrawsAQuestionBackIsNotATask() {
        #expect(!AgentLedger.clarifies(request: "estou cansado", reply: "Quer descansar?", smallTalk: false))
        #expect(AgentLedger.clarifies(request: planning, reply: "Qual é o mês?", smallTalk: false))
    }

    @Test func theAnswerToTheClarificationClosesItAfterASecondTaskTookFocus() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        session.observe(request: "nova tarefa: abre a calculadora", reply: "Calculadora aberta.", completed: true, ok: true, isTask: true, target: "Calculator", at: clock.now)
        #expect(session.ledger.focusTopic?.goal == "nova tarefa: abre a calculadora")
        // "março" is a short answer: it goes to the waiting task, not to the calculator that has the focus now.
        session.observe(request: "março", reply: "Pronto, o relatório de março está pronto.", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        let report = session.ledger.topics.first { $0.goal.hasPrefix("Planeje") }
        #expect(report?.status == .open)
        #expect(report?.pending == nil)
        #expect(session.ledger.topics.count == 2)
    }

    @Test func anUnrelatedQuestionNeverOverwritesThePendingQuestion() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        let before = session.ledger
        session.observe(request: "Qual o triplo de onze?", reply: "33.", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        session.observe(request: "Qual é a capital da Islândia?", reply: "Reykjavík.", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        #expect(session.ledger == before, "unrelated questions change nothing in the record")
        #expect(session.ledger.focusTopic?.pending == "Qual é o mês?")
    }

    @Test func withTaskMemoryOffTheClarificationIsNotHeldOrSaved() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        flags.holding = false
        let session = makeSession(flags, clock, file: file)
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        #expect(session.ledger.topics.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: Finished research: the QA case

    @Test func aFinishedResearchNeverBecomesATaskOrTakesFocus() async {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        final class Delivered { var texts: [String] = [] }
        let delivered = Delivered()
        let session = makeSession(flags, clock, file: file, research: { _, _ in "Reykjavík." })
        session.onResearchFinished = { delivered.texts.append($0) }

        #expect(session.startResearch("qual é a capital da Islândia. Responda só com o nome.", pt: true).hasPrefix("Pesquisando em segundo plano"))
        for _ in 0..<500 where delivered.texts.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(delivered.texts.count == 1)

        // Completed research leaves the running list, and its answer is recall data, not an open task.
        #expect(session.researchRunning.isEmpty)
        #expect(session.ledger.topics.isEmpty)
        #expect(session.ledger.focusTopic == nil)
        #expect(session.command("o que você está fazendo agora?", pt: true, working: nil).map { outcome -> Bool in
            if case .answer(let text, _) = outcome { return !text.contains("em andamento") && !text.contains("Islândia") }
            return false
        } == true, "status does not show the research as running")

        // The concurrent question is answered on its own: its '33' never joins the research.
        session.observe(request: "Qual o triplo de onze?", reply: "33.", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        #expect(session.ledger.topics.isEmpty)
        #expect(session.brief(pt: true).contains("“qual é a capital da Islândia. Responda só com o nome.” → “Reykjavík.”"))
        #expect(!session.brief(pt: true).contains("33"), "the arithmetic is not in the research")
    }

    // MARK: The QA sequence across a pause, a restart and a provider switch (resume12, resumeC12, teaching12)

    @Test func theQASequenceKeepsOneTaskAcrossPauseRestartAndProviderSwitch() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        let question = "Qual é o mês do relatório do projeto Horizonte?"

        // The request, then Flux asks for the month: one waiting task, and the question is a plain reply, not a failure.
        session.beginTurn(planning, isTask: true, target: nil, title: nil)
        session.observe(request: planning, reply: question, completed: true, ok: false, isTask: true, target: nil, at: clock.now)
        #expect(session.ledger.topics.count == 1)
        #expect(session.ledger.focusTopic?.status == .waiting)
        #expect(session.ledger.focusTopic?.steps.last?.kind == .reply)

        // "Pausa a tarefa" stops it. Flux is closed and opened: it comes back paused, still waiting, nothing repeated.
        #expect(session.command("Pausa a tarefa", pt: true, working: nil) == .answer("Pausei: “\(planning)”.", stopsTurn: false))
        let reopened = makeSession(flags, clock, file: file)
        _ = reopened.restore(pt: true)
        #expect(reopened.ledger.topics.count == 1)
        #expect(reopened.ledger.focusTopic?.status == .paused)
        #expect(reopened.ledger.focusTopic?.pending == question)

        // "Continua a tarefa" asks the same month again: no second task opens for the phrase.
        reopened.beginTurn("Continua a tarefa", isTask: true, target: nil, title: nil)
        #expect(reopened.ledger.topics.count == 1, "a phrase that manages the record is not a task")
        #expect(reopened.command("Continua a tarefa", pt: true, working: nil) == .resume)
        reopened.observe(request: "Continua a tarefa", reply: question, completed: true, ok: false, isTask: true, target: nil, at: clock.now)
        #expect(reopened.ledger.topics.count == 1)
        #expect(reopened.ledger.focusTopic?.status == .waiting)

        // The month answer is a new classified request, with a three-word heuristic. It answers the question; it is not a new task.
        let answer = "É abril, só me diga o título adequado. Não mexa em arquivos."
        reopened.beginTurn(answer, isTask: true, target: nil, title: nil)
        #expect(reopened.ledger.topics.count == 1, "the waiting question wins over the new-task heuristic")
        reopened.observe(request: answer, reply: "Relatório do Projeto Horizonte — Abril", completed: true, ok: true, isTask: true, target: nil, at: clock.now)
        #expect(reopened.ledger.topics.count == 1)
        #expect(reopened.ledger.focusTopic?.status == .open)
        #expect(reopened.ledger.focusTopic?.pending == nil)

        // "Concluí a tarefa" finishes that one task, and nothing pending is left.
        #expect(reopened.command("Concluí a tarefa", pt: true, working: "É abril") == .answer("Concluí: “\(planning)”.", stopsTurn: false))
        #expect(reopened.ledger.displayed.isEmpty)
        #expect(reopened.command("O que está pendente?", pt: true, working: nil) == .answer("Não tenho nenhuma tarefa aberta agora.", stopsTurn: false))
    }

    @Test func aNewTaskCueStillStartsAnotherTaskWhileAQuestionWaits() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: false, isTask: true, target: nil, at: clock.now)
        session.beginTurn("nova tarefa: planeje a revisão do contrato de aluguel", isTask: true, target: nil, title: nil)
        #expect(session.ledger.topics.count == 2, "an explicit new task is a new task")
        #expect(session.ledger.topics.first { $0.goal.hasPrefix("Planeje") }?.status == .waiting)
    }

    @Test func phrasesThatOnlyManageTheRecordNeverOpenOne() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        for phrase in ["cancela tudo", "o que está pendente?", "nova conversa", "continua"] {
            session.beginTurn(phrase, isTask: true, target: nil, title: nil)
            session.observe(request: phrase, reply: "Feito.", completed: true, ok: true, isTask: true, target: nil, at: clock.now)
        }
        #expect(session.ledger.topics.isEmpty, "status, cancel, new conversation and continue record nothing")
    }

    // MARK: An order while a question waits is not its answer

    @Test func ordersWithAVerbAreNeverTheAnswerToAWaitingQuestion() {
        #expect(AgentText.opensWithOrderVerb("abre o Safari"))
        #expect(AgentText.opensWithOrderVerb("Ei, escreve outro relatório"))
        #expect(AgentText.opensWithOrderVerb("escreve outro relatório"))
        #expect(!AgentText.opensWithOrderVerb("É abril, só me diga o título adequado. Não mexa em arquivos."))
        #expect(!AgentText.opensWithOrderVerb("Abril, escreve o título"))
        #expect(!AgentText.opensWithOrderVerb("Pode ser abril"))
    }

    @Test func anOrderWhileTheMonthIsAskedIsItsOwnTaskAndTheMonthStaysOpen() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: false, isTask: true, target: nil, at: clock.now)

        session.beginTurn("abre o Safari", isTask: true, target: nil, title: nil)
        session.observe(request: "abre o Safari", reply: "Safari aberto.", completed: true, ok: true, isTask: true, target: "Safari", at: clock.now)
        session.beginTurn("escreve outro relatório", isTask: true, target: nil, title: nil)
        session.observe(request: "escreve outro relatório", reply: "Escrevi.", completed: true, ok: true, isTask: true, target: nil, at: clock.now)

        #expect(session.ledger.topics.count == 3, "each order is its own task")
        let month = session.ledger.topics.first { $0.goal.hasPrefix("Planeje") }
        #expect(month?.status == .waiting, "the month is still asked")
        #expect(month?.pending == "Qual é o mês?")
    }

    @Test func theMonthAnswerStillCountsWhenAnotherOrderCameFirst() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: planning, reply: "Qual é o mês?", completed: true, ok: false, isTask: true, target: nil, at: clock.now)
        session.beginTurn("abre o Safari", isTask: true, target: nil, title: nil)
        session.observe(request: "abre o Safari", reply: "Safari aberto.", completed: true, ok: true, isTask: true, target: "Safari", at: clock.now)

        let answer = "É abril, só me diga o título adequado. Não mexa em arquivos."
        session.beginTurn(answer, isTask: true, target: nil, title: nil)
        session.observe(request: answer, reply: "Relatório do Projeto Horizonte — Abril", completed: true, ok: true, isTask: true, target: nil, at: clock.now)
        let month = session.ledger.topics.first { $0.goal.hasPrefix("Planeje") }
        #expect(month?.status == .open)
        #expect(month?.pending == nil)
        #expect(session.ledger.topics.count == 2, "the answer did not open a task of its own")
    }
}
