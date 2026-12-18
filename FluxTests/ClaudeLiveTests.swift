import Foundation
import Testing
@testable import Flux

/// The conversation's Claude process, played by shell scripts: no CLI, account or model involved.
@MainActor @Suite(.serialized) struct ClaudeLiveTests {
    /// Answers every message with a reply whose value is this process's id, so a test can tell one process from another.
    private static let echoPID = #"while IFS= read -r line; do printf '{"type":"result","is_error":false,"structured_output":{"action":"reply","value":"%s","target":""}}\n' "$$"; done"#

    private func launch(_ script: String) -> ClaudeLaunch {
        ClaudeLaunch(executable: "/bin/sh", arguments: ["-c", script], workspace: FileManager.default.temporaryDirectory,
                     environment: ["PATH": "/usr/bin:/bin"])
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func value(_ result: ProcessResult) throws -> String {
        try ClaudeConnection.decision(result, acted: false).value
    }

    @Test func oneProcessAnswersEveryTurnInTurn() async throws {
        let process = try ClaudeLiveProcess(launch(Self.echoPID))
        let first = try value(try await process.submit("um", timeout: 10))
        let second = try value(try await process.submit("dois", timeout: 10))
        #expect(first == second)
        #expect(process.isRunning)
        process.terminate()
    }

    @Test func aCancelledTurnEndsItsProcessAndSendsNothingElse() async throws {
        let process = try ClaudeLiveProcess(launch("read -r line; sleep 30"))
        let waiting = Task { try await process.submit("pergunta", timeout: 60) }
        try await Task.sleep(for: .milliseconds(200))
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(await eventually { !process.isRunning })
    }

    @Test func aTurnThatTakesTooLongTimesOutAndEndsItsProcess() async throws {
        let process = try ClaudeLiveProcess(launch("read -r line; sleep 30"))
        await #expect(throws: ProcessError.self) { try await process.submit("devagar", timeout: 0.5) }
        #expect(await eventually { !process.isRunning })
    }

    @Test func aProcessThatHasEndedTakesNothing() async throws {
        let process = try ClaudeLiveProcess(launch("exit 0"))
        #expect(await eventually { !process.isRunning })
        await #expect(throws: ClaudeWarmError.self) { try await process.submit("ninguém", timeout: 5) }
    }

    @Test func aConversationKeepsItsProcessForItsScopeAndNoOtherScope() async throws {
        let conversation = ClaudeConversation()
        let plan = launch(Self.echoPID)
        let first = try await conversation.turn("um", scope: "a", launch: { plan }, timeout: 10)
        #expect(first?.action == .reply)
        #expect(conversation.isLive(for: "a"))
        #expect(!conversation.isLive(for: "b"))
        conversation.retire()
        #expect(!conversation.isLive(for: "a"))
    }

    @Test func aDecisionThatAsksForTheMacEndsTheConversationWithoutActing() async throws {
        let conversation = ClaudeConversation()
        let asksForAction = launch(#"while IFS= read -r line; do printf '%s\n' '{"type":"result","is_error":false,"structured_output":{"action":"open_app","value":"Safari","target":""}}'; done"#)
        let decision = try await conversation.turn("abre o Safari", scope: "a", launch: { asksForAction }, timeout: 10)
        #expect(decision == nil)
        #expect(!conversation.isLive(for: "a"))
    }

    @Test func aProcessThatCannotStartFallsBackToTheRequestPath() async throws {
        let conversation = ClaudeConversation()
        let missing = ClaudeLaunch(executable: "/nonexistent/claude", arguments: [], workspace: FileManager.default.temporaryDirectory, environment: [:])
        let decision = try await conversation.turn("oi", scope: "a", launch: { missing }, timeout: 10)
        #expect(decision == nil)
    }

    @Test func theMessageCarriesTheEarlierTurnsOnlyWhenGiven() {
        #expect(ClaudeConversation.message(context: "", task: "oi") == "Job: oi")
        #expect(ClaudeConversation.message(context: "agora", task: "oi") == "Context from Flux for this request:\nagora\n\nJob: oi")
    }

    @Test func anOldTimeoutNeverEndsALaterTurn() async throws {
        let process = try ClaudeLiveProcess(launch(Self.echoPID))
        _ = try await process.submit("um", timeout: 0.3)
        // The first turn's timer was due 0.3 s after it began. It must not end this process, or the second turn.
        try await Task.sleep(for: .milliseconds(700))
        let answer = try value(try await process.submit("dois", timeout: 10))
        #expect(!answer.isEmpty)
        #expect(process.isRunning)
        process.terminate()
    }

    @Test func onlyTalkGoesToTheLiveProcess() {
        #expect(ClaudeConversation.isConversational("Minha cachorra se chama Pitanga."))
        #expect(ClaudeConversation.isConversational("Qual é o nome da minha cachorra?"))
        #expect(ClaudeConversation.isConversational("Que horas são agora?"))
        for request in ["Clica em Página 2.", "Você tem o Cua Driver?", "Pesquisa na web quanto custa um café", "Abre o Safari",
                        "Me lembra de ligar amanhã", "Manda uma mensagem para a Ana", "Volta para a Página 2.", "Calendário de amanhã"] {
            #expect(!ClaudeConversation.isConversational(request), "\(request) must go to the tools")
        }
    }
}
