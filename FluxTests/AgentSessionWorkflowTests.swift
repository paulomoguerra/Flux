import Foundation
import Testing
@testable import Flux

/// Long conversations run through the coordinator the way the Conductor drives it: phrases are answered at once, and each
/// other request is recorded when its turn ends. Time is a fixed clock that moves one minute per turn; the file is temporary.
@MainActor
@Suite struct AgentSessionWorkflowTests {
    final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    final class Switch {
        var on = true
    }

    /// One conversation: a session, the file it saves to, and its clock.
    @MainActor
    final class Conversation {
        let clock = Clock()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("agent-session-\(UUID().uuidString).json")
        let saving = Switch()
        private(set) var session: AgentSession!
        var turns = 0

        init() {
            session = makeSession()
        }

        func makeSession() -> AgentSession {
            let clock = clock
            return AgentSession(file: file, allowsSaving: { [saving] in saving.on }, clock: { clock.now },
                                research: { _, _ in "unused" })
        }

        /// Restarts Flux: a new session reads the same file, and the old one is dropped.
        func restart() -> String? {
            session = makeSession()
            return session.restore(pt: true)
        }

        /// One request. A phrase is answered at once; anything else is a turn that is recorded when it ends.
        @discardableResult
        func say(_ request: String, reply: String? = nil, target: String? = nil, isTask: Bool = true, working: String? = nil,
                 completed: Bool = true, ok: Bool = true) -> AgentSession.Outcome? {
            turns += 1
            clock.now.addTimeInterval(60)
            if let outcome = session.command(request, pt: true, working: working) { return outcome }
            if let reply {
                session.observe(request: request, reply: reply, completed: completed, ok: ok, isTask: isTask, target: target, at: clock.now)
            }
            return nil
        }

        func answer(_ outcome: AgentSession.Outcome?) -> String? {
            if case .answer(let text, _)? = outcome { return text }
            return nil
        }
    }

    @Test func twentySevenTurnsWithInterruptionsCorrectionsAppSwitchesAndRestarts() throws {
        let c = Conversation()
        defer { try? FileManager.default.removeItem(at: c.file) }

        // Turns 1–9: two tasks, a question, an unrelated question, a correction and a new topic.
        c.say("abre o relatório de vendas no Numbers", reply: "Abri o relatório de vendas.", target: "Numbers")
        let status = c.say("o que você está fazendo agora?")
        #expect(c.answer(status)?.contains("relatório") == true, "the open report is named")
        c.say("exporta o relatório em PDF", reply: "Exportei. Em qual pasta você quer salvar?", target: "Numbers")
        #expect(c.session.ledger.focusTopic?.status == .waiting)
        c.say("que horas são?", reply: "São 10 horas.", target: nil, isTask: false)
        #expect(c.session.ledger.focusTopic?.pending == "Em qual pasta você quer salvar?", "an unrelated question leaves the question open")
        c.say("nova tarefa: abre a calculadora", reply: "Calculadora aberta.", target: "Calculator")
        #expect(c.answer(c.say("o que está pendente?"))?.contains("Em qual pasta") == true, "the pending question is listed")

        // Turn 7: "continua a tarefa 2" puts the report back in front (the calculator is number 1, the most recent),
        // and its answer closes the question.
        let report = try #require(c.session.ledger.topics.first { $0.goal.contains("relatório") }?.id)
        #expect(c.session.ledger.number(2) == report)
        let resumed = c.say("continua a tarefa 2")
        #expect(resumed == .resume)
        #expect(c.session.resuming == report)
        c.session.observe(request: "continua a tarefa 2", reply: "Salvei em Documentos.", completed: true, ok: true, isTask: false,
                          target: "Numbers", at: c.clock.now)
        c.turns += 1
        #expect(c.session.ledger.focusTopic?.status == .open)
        #expect(c.session.ledger.focusTopic?.pending == nil)

        c.say("não, era a pasta Downloads", reply: "Pronto, em Downloads.", target: "Numbers", isTask: false)
        #expect(c.session.brief(pt: true).contains("corrigido para: “não, era a pasta Downloads”"))

        c.say("procura o preço do café no Safari", reply: "Achei três preços.", target: "Safari")
        #expect(c.session.ledger.focusTopic?.goal == "procura o preço do café no Safari", "the new topic has focus")

        // Turns 10–12: a stopped turn. Cancelling the running coffee search must not bring it back.
        let cancelled = c.say("cancela a tarefa", working: "procura mais lojas de café no Safari")
        #expect(c.answer(cancelled)?.hasPrefix("Cancelei") == true)
        #expect(cancelled == .answer(c.answer(cancelled) ?? "", stopsTurn: true))
        c.session.observe(request: "procura mais lojas de café no Safari", reply: "", completed: false, ok: false, isTask: true,
                          target: "Safari", at: c.clock.now)
        c.turns += 1
        #expect(c.session.ledger.topics.count == 2, "the cancelled search did not come back")
        #expect(!c.session.ledger.topics.contains { $0.goal.contains("lojas") })

        // Pausing the report while its turn runs stops that turn, and the stopped turn is recorded without reopening it.
        let paused = c.say("pausa a tarefa", working: "exporta o relatório de novo")
        #expect(paused == .answer("Pausei: “abre o relatório de vendas no Numbers”.", stopsTurn: true))
        c.session.observe(request: "exporta o relatório de novo", reply: "", completed: false, ok: false, isTask: true,
                          target: "Numbers", at: c.clock.now)
        c.turns += 1
        #expect(c.session.ledger.topic(report)?.status == .paused)
        #expect(c.session.ledger.topic(report)?.steps.last?.kind == .interrupted)

        // Turns 13–16: the report comes back by its words, a private app is kept hidden, and the search moves to Safari.
        c.say("volta para o relatório", reply: "Está aberto no Numbers.", target: "Numbers", isTask: false)
        #expect(c.session.ledger.topic(report)?.status == .open, "returning by its words reopens it")
        #expect(c.session.ledger.focus == report)
        c.say("abre o Mail e procura a fatura de março", reply: "Abri o Mail.", target: "Mail")
        let hidden = try #require(c.session.ledger.displayed.first)
        #expect(hidden.goal == AgentLedger.hiddenGoal, "a task about a private app keeps no words")
        #expect(hidden.target == nil)
        #expect(c.answer(c.say("cancela a tarefa 1"))?.hasPrefix("Cancelei") == true)
        c.say("procura no Safari o preço do relatório", reply: "Achei o preço.", target: "Safari", isTask: true)
        #expect(c.session.ledger.topic(report)?.target == "Safari", "the latest app is the one the topic is about")
        #expect(c.answer(c.say("o que está pendente?"))?.contains("relatório") == true)

        // Turns 17–19: Flux is closed and opened. Everything open comes back paused, nothing repeats, and "continua" resumes it.
        let before = c.session.ledger
        let note = c.restart()
        #expect(note?.contains("pausei") == true)
        #expect(c.session.ledger.topics.allSatisfy { $0.status == .paused && $0.restored })
        #expect(c.session.ledger.topics.map(\.steps) == before.topics.map(\.steps), "no step is replayed by the restart")
        let continued = c.say("continua")
        #expect(continued == .resume)
        #expect(c.session.brief(pt: true).contains("O usuário pediu para continuar “abre o relatório de vendas no Numbers”"))
        c.session.observe(request: "continua", reply: "Falta enviar o arquivo. Quer que eu envie?", completed: true, ok: true, isTask: false,
                          target: "Numbers", at: c.clock.now)
        c.turns += 1
        #expect(c.session.ledger.focusTopic?.status == .waiting)

        // Turns 20–24: a model switch keeps the record; a correction, then a second topic.
        #expect(c.session.brief(pt: true).contains("relatório"), "a different brain is told the same open tasks")
        c.say("sim, envia", reply: "Enviado.", target: "Numbers", isTask: false)
        #expect(c.session.ledger.focusTopic?.status == .open, "a yes answers the question")
        c.say("qual era o relatório de vendas mesmo?", reply: "O relatório de vendas, enviado.", target: "Numbers", isTask: false)
        c.say("não, era em Documentos", reply: "Ok, em Documentos.", target: "Numbers", isTask: false)
        c.say("cria uma nota com a lista de compras no Notas", reply: "Criei a nota.", target: "Notes")
        #expect(c.session.ledger.focusTopic?.goal == "cria uma nota com a lista de compras no Notas", "the new topic is in focus")

        // Turns 25–27: status while working, a new conversation, and an empty status.
        let working = c.say("o que você está fazendo agora?", working: "cria uma nota com a lista de compras")
        #expect(c.answer(working)?.hasPrefix("Agora estou com: “cria uma nota") == true)
        #expect(c.answer(working)?.contains("relatório") == true)
        let fresh = c.say("nova conversa")
        #expect(fresh == .newConversation("Conversa nova. O que estava em aberto ficou para trás."))
        #expect(c.session.ledger.topics.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: c.file.path), "an empty record leaves no file behind")
        #expect(c.answer(c.say("status"))?.contains("Não tenho nenhuma tarefa aberta") == true)

        #expect(c.turns >= 25, "\(c.turns) turns")
    }

    @Test func exposureForTheBrainAfterTwentyTurnsNamesTargetCorrectionTopicSwitchAndReturn() {
        let c = Conversation()
        defer { try? FileManager.default.removeItem(at: c.file) }
        c.say("abre o relatório de vendas no Numbers", reply: "Abri.", target: "Numbers")
        c.say("exporta o relatório", reply: "Em qual pasta você quer?", target: "Numbers")
        for index in 0..<12 {
            c.say("que dia é hoje \(index)?", reply: "Hoje é um dia qualquer.", target: nil, isTask: false)
        }
        c.say("não, era a pasta Downloads", reply: "Ok, em Downloads.", target: "Numbers", isTask: false)
        c.say("procura o preço do café no Safari", reply: "Achei preços.", target: "Safari")
        for index in 0..<6 {
            c.say("qual é o preço \(index)?", reply: "É barato.", target: "Safari", isTask: false)
        }
        c.say("volta para o relatório", reply: "Abri de novo.", target: "Numbers", isTask: false)
        #expect(c.turns >= 20)

        let brief = c.session.brief(pt: true)
        #expect(brief.contains("app: Numbers"), "task target")
        #expect(brief.contains("corrigido para: “não, era a pasta Downloads”"), "corrected value")
        #expect(brief.contains("“abre o relatório de vendas no Numbers”"), "the original task")
        #expect(brief.contains("“procura o preço do café no Safari”"), "the other topic")
        let focusLine = brief.split(separator: "\n").first { $0.contains("em foco") }.map(String.init) ?? ""
        #expect(focusLine.contains("relatório"), "the return: the report is back in focus")
        #expect(brief.count <= AgentSession.briefBudget)
    }

    @Test func nothingIsKeptWhenSavingIsNotAllowed() throws {
        let c = Conversation()
        defer { try? FileManager.default.removeItem(at: c.file) }
        c.saving.on = false
        c.say("abre o relatório de vendas no Numbers", reply: "Abri.", target: "Numbers")
        #expect(!FileManager.default.fileExists(atPath: c.file.path), "remembering is off: no file")
        #expect(c.restart() == nil)
        #expect(c.session.ledger.topics.isEmpty, "and nothing comes back")
    }

    @Test func aFileWrittenBeforeRememberingWasTurnedOffIsDeletedOnStart() {
        let c = Conversation()
        defer { try? FileManager.default.removeItem(at: c.file) }
        c.say("abre o relatório de vendas no Numbers", reply: "Abri.", target: "Numbers")
        #expect(FileManager.default.fileExists(atPath: c.file.path))
        c.saving.on = false
        _ = c.restart()
        #expect(!FileManager.default.fileExists(atPath: c.file.path))
        #expect(c.session.ledger.topics.isEmpty)
    }

    @Test func clearingTasksErasesTheRecordAndItsFile() {
        let c = Conversation()
        defer { try? FileManager.default.removeItem(at: c.file) }
        c.say("abre o relatório de vendas no Numbers", reply: "Abri.", target: "Numbers")
        #expect(c.say("limpa as tarefas") == .clearTasks("Tarefas apagadas."))
        #expect(c.session.ledger.topics.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: c.file.path))
    }

    @Test func englishPhrasesWorkTheSameWay() {
        let c = Conversation()
        defer { try? FileManager.default.removeItem(at: c.file) }
        c.say("open the quarterly report in Numbers", reply: "Opened the report.", target: "Numbers")
        let status = c.session.command("what are you doing right now?", pt: false, working: nil)
        #expect(c.answer(status)?.contains("quarterly report") == true)
        #expect(c.session.command("pause the task", pt: false, working: "open the quarterly report") == .answer("Paused: “open the quarterly report in Numbers”.", stopsTurn: true))
        #expect(c.session.command("continue the task", pt: false, working: nil) == .resume)
        #expect(c.session.command("new conversation", pt: false, working: nil) == .newConversation("New conversation. What was open is set aside."))
        // Nothing is open now, yet "cancel everything" still stops a turn that is under way, and says nothing was open otherwise.
        #expect(c.session.command("cancel everything", pt: false, working: "still running") == .answer("Stopped what was under way.", stopsTurn: true))
        #expect(c.session.command("cancel everything", pt: false, working: nil) == .answer("", stopsTurn: false), "the Conductor says 'nothing' once")
    }
}
