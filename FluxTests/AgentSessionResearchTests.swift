import Foundation
import Testing
@testable import Flux

/// Background research: how many run at once, when they give up, and what a stop does to a result that is still coming.
@MainActor
@Suite struct AgentSessionResearchTests {
    /// Holds each research question open until the test answers it, so every step is decided by the test.
    actor Gate {
        private var waiting: [CheckedContinuation<String, Error>] = []
        var count: Int { waiting.count }

        func answer() async throws -> String {
            try await withCheckedThrowingContinuation { waiting.append($0) }
        }

        func finish(_ text: String) {
            let all = waiting
            waiting = []
            for continuation in all { continuation.resume(returning: text) }
        }
    }

    final class Delivered {
        var texts: [String] = []
    }

    /// Lets the main actor and the research tasks run until `condition` holds, for a bounded number of turns.
    private func settle(_ condition: () async -> Bool) async {
        for _ in 0..<2_000 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    private func session(gate: Gate? = nil, timeout: Duration = .seconds(60), delivered: Delivered) -> AgentSession {
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let session = AgentSession(file: FileManager.default.temporaryDirectory.appendingPathComponent("research-\(UUID().uuidString).json"),
                                   allowsSaving: { false }, clock: { clock }, timeout: timeout,
                                   research: { question, _ in
                                       if let gate { return try await gate.answer() }
                                       try await Task.sleep(for: .seconds(30))
                                       return "late \(question)"
                                   })
        session.onResearchFinished = { delivered.texts.append($0) }
        return session
    }

    @Test func twoQuestionsRunAtOnceAndAThirdWaits() async {
        let gate = Gate()
        let delivered = Delivered()
        let research = session(gate: gate, delivered: delivered)
        #expect(research.startResearch("qual é a capital da Austrália", pt: true).hasPrefix("Pesquisando em segundo plano"))
        #expect(research.startResearch("quem escreveu Dom Casmurro", pt: true).hasPrefix("Pesquisando em segundo plano"))
        #expect(research.researchRunning.count == 2)
        let third = research.startResearch("qual é a população do Chile", pt: true)
        #expect(third.hasPrefix("Já tenho 2 pesquisas"), "no third question starts while two run")
        #expect(research.researchRunning.count == 2)

        await settle { await gate.count == 2 }
        await gate.finish("Canberra.")
        await settle { delivered.texts.count == 2 }
        #expect(delivered.texts.count == 2)
        #expect(delivered.texts.allSatisfy { $0.contains("Canberra.") })
        #expect(research.researchRunning.isEmpty, "finished questions free their places")
        #expect(research.startResearch("qual é a população do Chile", pt: true).hasPrefix("Pesquisando"))
        await settle { await gate.count == 1 }
        await gate.finish("Chile.")
        await settle { delivered.texts.count == 3 }
    }

    @Test func aStopDropsTheResultThatIsStillComing() async {
        let gate = Gate()
        let delivered = Delivered()
        let research = session(gate: gate, delivered: delivered)
        _ = research.startResearch("qual é a capital da Austrália", pt: true)
        await settle { await gate.count == 1 }

        let reply = research.command("para a pesquisa", pt: true, working: nil)
        #expect(reply == .answer("Parei 1 pesquisa(s) em segundo plano.", stopsTurn: false))
        #expect(research.researchRunning.isEmpty)

        await gate.finish("Canberra.")
        try? await Task.sleep(for: .milliseconds(50))   // a late delivery gets every chance to show up
        #expect(delivered.texts.isEmpty, "a stopped question never speaks")
    }

    @Test func aQuestionThatTakesTooLongFreesItsPlaceAndSaysSo() async {
        let delivered = Delivered()
        let research = session(timeout: .milliseconds(30), delivered: delivered)
        _ = research.startResearch("qual é a população do Chile", pt: true)
        await settle { delivered.texts.count == 1 }
        #expect(delivered.texts == ["Pesquisa não concluída: “qual é a população do Chile”. Não terminou a tempo."])
        #expect(research.researchRunning.isEmpty, "the place is free again")
        #expect(research.startResearch("outra pergunta", pt: true).hasPrefix("Pesquisando"))
        // The question started after the timeout is still open: its answer is not needed here.
        _ = research.command("para a pesquisa", pt: true, working: nil)
    }

    @Test func aSensitiveQuestionIsNotSentAnywhere() async {
        let delivered = Delivered()
        let research = session(delivered: delivered)
        let reply = research.startResearch("pesquisa a senha do meu banco", pt: true)
        #expect(reply == "Não pesquiso dados sensíveis, como senhas ou códigos.")
        #expect(research.researchRunning.isEmpty)
    }

    @Test func aFinishedAnswerIsRecordedInTheTaskRecord() async {
        let gate = Gate()
        let delivered = Delivered()
        let research = session(gate: gate, delivered: delivered)
        _ = research.startResearch("qual é a capital da Austrália", pt: true)
        await settle { await gate.count == 1 }
        await gate.finish("Canberra é a capital.")
        await settle { delivered.texts.count == 1 }
        #expect(delivered.texts.first == "Pesquisa pronta: “qual é a capital da Austrália”. Canberra é a capital.")
        let brief = research.brief(pt: true)
        #expect(brief.contains("→ “Canberra é a capital.”"), "the answer reaches the next brain as recalled data")
        #expect(research.ledger.topics.isEmpty, "a finished research is never an open task")
    }

    @Test func foregroundCommandsKeepWorkingWhileResearchRuns() async {
        let gate = Gate()
        let delivered = Delivered()
        let research = session(gate: gate, delivered: delivered)
        _ = research.startResearch("qual é a capital da Austrália", pt: true)
        await settle { await gate.count == 1 }
        #expect(research.command("status", pt: true, working: nil) == .answer(
            "Em segundo plano: “qual é a capital da Austrália” (há 0 min).", stopsTurn: false))
        #expect(research.command("que horas são?", pt: true, working: nil) == nil, "an ordinary request is not taken by research")
        #expect(research.researchRunning.count == 1, "and research is not stopped by it")
        await gate.finish("Canberra.")
    }

    @Test func aNewConversationStopsResearchAndItsResultNeverLands() async {
        let gate = Gate()
        let delivered = Delivered()
        let research = session(gate: gate, delivered: delivered)
        _ = research.startResearch("qual é a capital da Austrália", pt: true)
        await settle { await gate.count == 1 }
        let outcome = research.command("nova conversa", pt: true, working: nil)
        #expect(outcome == .newConversation("Conversa nova. Parei 1 pesquisa(s)."))
        await gate.finish("Canberra.")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(delivered.texts.isEmpty)
    }
}
