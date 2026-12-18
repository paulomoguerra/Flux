import Foundation
import Testing
@testable import Flux

/// The conversation's memory, and the rules that decide whether a live Codex thread may take the next request.
/// Nothing here starts a process: the rules are checked directly, with the events a fake Codex would send.
@Suite struct ConversationHistoryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func filled(_ count: Int) -> ConversationHistory {
        var history = ConversationHistory()
        for number in 0..<count {
            history.record(request: "pedido \(number)", outcome: "feito \(number)", acted: number % 2 == 0, isPrivate: false,
                           at: now, started: history.generation)
        }
        return history
    }

    @Test func aFinishedTurnIsKeptWithWhatReallyHappened() {
        let history = filled(1)
        #expect(history.entries == [.init(request: "pedido 0", outcome: "feito 0", acted: true, revoked: false)])
        let text = history.rendered()
        #expect(text.hasPrefix(ConversationHistory.header))
        #expect(text.contains("User: “pedido 0” → Flux: feito 0 [acted on the Mac]"))
    }

    @Test func nothingIsRenderedWhenNothingHappened() {
        #expect(ConversationHistory().rendered().isEmpty)
    }

    @Test func theHistoryIsBoundedByTurnsAndKeepsTheNewest() {
        let history = filled(ConversationHistory.maxTurns + 5)
        #expect(history.entries.count == ConversationHistory.maxTurns)
        #expect(history.entries.first?.request == "pedido 5")
        let text = history.rendered()
        #expect(!text.contains("“pedido 0”"))
        #expect(text.contains("“pedido \(ConversationHistory.maxTurns + 4)”"))
    }

    @Test func theRenderingIsBoundedByCharactersAndSaysWhatWasLeftOut() {
        var history = ConversationHistory()
        let long = String(repeating: "palavra ", count: 200)
        for number in 0..<12 {
            history.record(request: "\(number) " + long, outcome: long, acted: false, isPrivate: false, at: now, started: history.generation)
        }
        let text = history.rendered()
        #expect(text.count <= ConversationHistory.maxCharacters)
        #expect(text.contains("earlier turn"))
        #expect(text.contains("“11 "))
        #expect(!text.contains("“0 palavra"))
    }

    @Test func aPrivateExchangeKeepsNeitherItsWordingNorItsDetail() {
        var history = ConversationHistory()
        history.record(request: "manda a senha do banco para mim", outcome: "Enviei o código 123456", acted: true, isPrivate: true,
                       at: now, started: history.generation)
        #expect(history.entries.first?.request == "")
        #expect(history.entries.first?.outcome == ConversationHistory.privateOutcome)
        let text = history.rendered()
        #expect(!text.contains("senha") && !text.contains("123456"))
        #expect(text.contains("Private exchange → Flux: " + ConversationHistory.privateOutcome))
    }

    @Test func aRefusalStaysRevokedAndNothingLaterRevivesIt() {
        var history = ConversationHistory()
        history.record(request: "manda a mensagem para a Ana", outcome: "The user said no, so nothing was done.", acted: false, revoked: true,
                       isPrivate: false, at: now, started: history.generation)
        history.record(request: "e agora?", outcome: "Pronto.", acted: false, isPrivate: false, at: now, started: history.generation)
        let text = history.rendered()
        #expect(text.contains("[revoked: the user said no or took it back; nothing from it stands]"))
        #expect(text.contains("An approval given earlier authorizes nothing now"))
        #expect(history.entries.last?.revoked == false)
    }

    @Test func aTurnThatBeganBeforeAClearWritesNothing() {
        var history = ConversationHistory()
        let started = history.generation
        history.clear()
        let kept = history.record(request: "faz isso", outcome: "feito", acted: true, isPrivate: false, at: now, started: started)
        #expect(!kept)
        #expect(history.isEmpty)
        #expect(history.generation == started + 1)
    }

    @Test func aConversationEndsAfterItsIdleLimitAndLeavesNothingBehind() {
        var history = filled(2)
        // Mutating calls are stored first: a macro argument must not change the value it tests.
        let early = history.expireIfIdle(now: now.addingTimeInterval(ConversationHistory.idleLimit - 1))
        #expect(!early)
        #expect(!history.isEmpty)
        let late = history.expireIfIdle(now: now.addingTimeInterval(ConversationHistory.idleLimit + 1))
        #expect(late)
        #expect(history.isEmpty)
        #expect(history.rendered().isEmpty)
    }

    @Test func flatteningKeepsOneLineAndTheWords() {
        #expect(ConversationHistory.flatten("a\nb   c\t d") == "a b c d")
        #expect(ConversationHistory.clip("abcdef", 4) == "abc…")
    }
}

@Suite struct CodexThreadRulesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aThreadIsReusedOnlyForItsOwnScopeWhileYoungAndRecent() {
        #expect(CodexThreadRules.reusable(threadScope: "a", scope: "a", turns: 3, lastEnded: now, now: now))
        // A changed scope (language, brain, model, workspace, sharing) never reuses it.
        #expect(!CodexThreadRules.reusable(threadScope: "a", scope: "b", turns: 3, lastEnded: now, now: now))
        #expect(!CodexThreadRules.reusable(threadScope: nil, scope: "a", turns: 0, lastEnded: nil, now: now))
        // The turn limit starts a new thread, which takes the history as its opening.
        #expect(!CodexThreadRules.reusable(threadScope: "a", scope: "a", turns: CodexThreadRules.maxTurns, lastEnded: now, now: now))
        // Long idle time ends the thread.
        #expect(!CodexThreadRules.reusable(threadScope: "a", scope: "a", turns: 1, lastEnded: now,
                                           now: now.addingTimeInterval(CodexThreadRules.idleLimit + 1)))
        #expect(CodexThreadRules.reusable(threadScope: "a", scope: "a", turns: 1, lastEnded: now,
                                          now: now.addingTimeInterval(CodexThreadRules.idleLimit - 1)))
    }

    @Test func aLateEventOfAnEarlierTurnNeverReachesTheNextOne() {
        // Once the next turn knows its id, an event naming the earlier turn is dropped.
        #expect(!CodexThreadRules.belongs(eventThread: "t1", eventTurn: "turn-old", turnThread: "t1", turnID: "turn-new"))
        #expect(CodexThreadRules.belongs(eventThread: "t1", eventTurn: "turn-new", turnThread: "t1", turnID: "turn-new"))
        // Events of another, retired thread never reach the turn.
        #expect(!CodexThreadRules.belongs(eventThread: "t0", eventTurn: "turn-new", turnThread: "t1", turnID: "turn-new"))
        // Before the id is known, the thread decides: the turn is the only one running on it.
        #expect(CodexThreadRules.belongs(eventThread: "t1", eventTurn: "turn-any", turnThread: "t1", turnID: nil))
        #expect(!CodexThreadRules.belongs(eventThread: nil, eventTurn: nil, turnThread: "t1", turnID: nil))
    }

    @Test func aThreadMayOutliveATurnOnlyWhenNothingIsPrivateOrUnshared() {
        // Shared context, task memory on, no private window and no answers-only request: the only case that keeps the thread.
        #expect(CodexThreadRules.keepsThread(shareContext: true, taskMemory: true, privateContext: false, answersOnly: false))
        #expect(!CodexThreadRules.keepsThread(shareContext: false, taskMemory: true, privateContext: false, answersOnly: false))
        #expect(!CodexThreadRules.keepsThread(shareContext: true, taskMemory: false, privateContext: false, answersOnly: false))
        #expect(!CodexThreadRules.keepsThread(shareContext: true, taskMemory: true, privateContext: true, answersOnly: false))
        #expect(!CodexThreadRules.keepsThread(shareContext: true, taskMemory: true, privateContext: false, answersOnly: true))
        // Every combination that is not the one above is one-shot.
        var kept = 0
        for share in [true, false] { for memory in [true, false] { for privateNow in [true, false] { for answers in [true, false] {
            if CodexThreadRules.keepsThread(shareContext: share, taskMemory: memory, privateContext: privateNow, answersOnly: answers) { kept += 1 }
        } } } }
        #expect(kept == 1)
    }

    @Test func theTurnIdComesFromEitherShapeOfAnEvent() {
        #expect(CodexThreadRules.turnID(in: ["turnId": "a"]) == "a")
        #expect(CodexThreadRules.turnID(in: ["turn": ["id": "b"]]) == "b")
        #expect(CodexThreadRules.turnID(in: [:]) == nil)
    }
}

@MainActor @Suite struct ResearchAndOutcomeTests {
    @Test func aResearchAnswerIsTheResultOfOneJsonRun() throws {
        let answered = ProcessResult(status: 0, stdout: #"{"type":"result","is_error":false,"result":"Resposta curta."}"#, stderr: "")
        #expect(try ClaudeConnection.researchAnswer(answered) == "Resposta curta.")
        #expect(throws: JobError.self) {
            try ClaudeConnection.researchAnswer(ProcessResult(status: 0, stdout: #"{"is_error":true,"result":"x"}"#, stderr: ""))
        }
        #expect(throws: JobError.self) {
            try ClaudeConnection.researchAnswer(ProcessResult(status: 1, stdout: #"{"is_error":false,"result":"x"}"#, stderr: "boom"))
        }
        #expect(throws: JobError.self) {
            try ClaudeConnection.researchAnswer(ProcessResult(status: 0, stdout: #"{"is_error":false,"result":"   "}"#, stderr: ""))
        }
    }

    @Test func aStoppedOrRefusedJobIsWrittenAsItEnded() {
        let refused = OnDemandRunner.outcome(.declined)
        #expect(refused.text == "The user said no, so nothing was done." && refused.revoked)
        let stopped = OnDemandRunner.outcome(.stopped)
        #expect(stopped.text.hasPrefix("Stopped") && !stopped.revoked)
        let failed = OnDemandRunner.outcome(.failed("O Codex demorou demais. Parei."))
        #expect(failed.text == "O Codex demorou demais. Parei. Nothing was confirmed." && !failed.revoked)
        let finished = OnDemandRunner.outcome(.finished("Pronto."))
        #expect(finished.text == "Pronto." && !finished.revoked)
    }
}
