import Foundation
import Testing
@testable import Flux

/// The guards around the task record: a turn that ends after a clear writes nothing, keeping turns off holds nothing,
/// a question from before a restart never reads as approval, and "stop everything" reaches research.
@MainActor
@Suite struct AgentSessionGuardTests {
    final class Flags {
        var holding = true
        var saving = true
    }

    final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func makeSession(_ flags: Flags, _ clock: Clock, file: URL, research: @escaping (String, Lang) async throws -> String = { _, _ in "" }) -> AgentSession {
        AgentSession(file: file, allowsSaving: { flags.saving }, holding: { flags.holding }, clock: { clock.now },
                     research: research)
    }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("agent-guard-\(UUID().uuidString).json")
    }

    @Test func aTurnThatEndsAfterTheRecordWasClearedWritesNothingBack() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        let started = session.generation
        session.observe(request: "abre o relatório", reply: "Abri.", completed: true, ok: true, isTask: true, target: "Numbers", at: clock.now)
        #expect(session.ledger.topics.count == 1)

        // The user clears the record while that turn was still running: when the turn ends, it must not bring topics back.
        #expect(session.command("limpa as tarefas", pt: true, working: nil) == .clearTasks("Tarefas apagadas."))
        session.observe(request: "exporta o relatório", reply: "Exportei.", completed: true, ok: true, isTask: true, target: "Numbers",
                        at: clock.now, generation: started)
        #expect(session.ledger.topics.isEmpty, "a stale turn is not written back")
        #expect(!FileManager.default.fileExists(atPath: file.path))

        // A turn that started after the clear is recorded as usual.
        session.observe(request: "abre a calculadora", reply: "Abri.", completed: true, ok: true, isTask: true, target: "Calculator",
                        at: clock.now, generation: session.generation)
        #expect(session.ledger.topics.map(\.goal) == ["abre a calculadora"])
    }

    @Test func withKeepingTurnsOffNothingIsHeldRecalledOrBriefed() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: "abre o relatório", reply: "Abri.", completed: true, ok: true, isTask: true, target: "Numbers", at: clock.now)
        flags.holding = false

        // The record's own phrases are not answered from memory: they go to the brain as ordinary words.
        #expect(session.command("o que está pendente?", pt: true, working: nil) == nil)
        #expect(session.command("continua", pt: true, working: nil) == nil)
        #expect(session.command("pausa a tarefa", pt: true, working: nil) == nil)
        #expect(session.brief(pt: true).isEmpty)

        // Nothing new is recorded, and nothing old is used.
        session.observe(request: "procura o café", reply: "Achei.", completed: true, ok: true, isTask: true, target: "Safari", at: clock.now)
        #expect(session.ledger.topics.count == 1)

        // New conversation still works, so the user can always reset what was kept.
        #expect(session.command("nova conversa", pt: true, working: nil) == .newConversation("Conversa nova. O que estava em aberto ficou para trás."))
    }

    @Test func aQuestionFromBeforeARestartIsLabelledAsNoApproval() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: "exporta o relatório", reply: "Em qual pasta você quer salvar?", completed: true, ok: true, isTask: true,
                        target: "Numbers", at: clock.now)
        #expect(session.brief(pt: true).contains("Em qual pasta"))

        // Flux is closed and opened: a new session reads the same record.
        let reopened = makeSession(flags, clock, file: file)
        _ = reopened.restore(pt: true)
        let brief = reopened.brief(pt: true)
        #expect(brief.contains("é de antes do reinício do Flux"), "a yes after a restart is not an approval")
        #expect(brief.contains("pausada ao reabrir o Flux"))
    }

    @Test func statusIncludesWhatIsWatchedAndWhatIsRunning() async {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file, research: { _, _ in
            try await Task.sleep(for: .seconds(30))
            return "late"
        })
        session.watchers = { ["Vigiando: “Terminal”."] }
        _ = session.startResearch("qual é a capital da Austrália", pt: true)
        let status = session.statusText(pt: true, working: "exporta o relatório")
        #expect(status.hasPrefix("Agora estou com: “exporta o relatório”."))
        #expect(status.contains("Vigiando: “Terminal”."))
        #expect(status.contains("Em segundo plano: “qual é a capital da Austrália”"))
        #expect(session.stopAllResearch() == 1)
    }

    @Test func stopEverythingReachesResearchAndNothingLateLands() async {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        final class Late { var texts: [String] = [] }
        let late = Late()
        let session = makeSession(flags, clock, file: file, research: { _, _ in
            try await Task.sleep(for: .milliseconds(40))
            return "Canberra."
        })
        session.onResearchFinished = { late.texts.append($0) }
        _ = session.startResearch("qual é a capital da Austrália", pt: true)
        #expect(session.stopAllResearch() == 1)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(late.texts.isEmpty, "a question stopped by 'stop everything' never speaks")
    }

    @Test func aTurnOfAWrittenStatusAloneIsNotRecordedAsATask() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.observe(request: "o que você está fazendo agora?", reply: "Nada.", completed: true, ok: true, isTask: false, target: nil, at: clock.now)
        #expect(session.ledger.topics.isEmpty, "a question that is no task is not a topic")
    }

    @Test func thePrivacyOfAWindowCountsNotOnlyItsAppName() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        // A browser on mail is private, even though the app is an ordinary browser.
        session.observe(request: "lê a caixa de entrada", reply: "Tem três mensagens.", completed: true, ok: true, isTask: true,
                        target: "Safari", title: "Gmail – Caixa de entrada", at: clock.now)
        #expect(session.ledger.focusTopic?.goal == AgentLedger.hiddenGoal)
        #expect(session.ledger.focusTopic?.target == nil)
    }

    @Test func aTopicIsFoundWhileItsFirstTurnRuns() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.beginTurn("abre o relatório", isTask: true, target: "Numbers", title: nil)
        #expect(session.ledger.topics.count == 1, "open from the first moment")
        #expect(session.command("pausa a tarefa", pt: true, working: "abre o relatório") ==
                .answer("Pausei: “abre o relatório”.", stopsTurn: true))
    }

    @Test func cancellingTheFirstTurnStopsItAndItNeverComesBack() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.beginTurn("procura o café", isTask: true, target: "Safari", title: nil)
        #expect(session.command("cancela a tarefa", pt: true, working: "procura o café") ==
                .answer("Cancelei: “procura o café”.", stopsTurn: true))
        session.observe(request: "procura o café", reply: "", completed: false, ok: false, isTask: true, target: "Safari", at: clock.now)
        #expect(session.ledger.topics.isEmpty, "the stopped turn does not bring the task back")
    }

    @Test func aLateAnswerForAFinishedTaskDoesNotReopenIt() {
        let flags = Flags(), clock = Clock(), file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let session = makeSession(flags, clock, file: file)
        session.beginTurn("envia o relatório", isTask: true, target: "Numbers", title: nil)
        #expect(session.command("terminei a tarefa", pt: true, working: "envia o relatório") == .answer("Concluí: “envia o relatório”.", stopsTurn: false))
        session.observe(request: "envia o relatório", reply: "Enviado para a Ana?", completed: true, ok: true, isTask: true, target: "Numbers", at: clock.now)
        #expect(session.ledger.displayed.isEmpty)
        #expect(session.ledger.finished.count == 1)
    }
}
