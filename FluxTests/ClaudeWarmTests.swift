import Foundation
import Testing
@testable import Flux

/// The waiting Claude Code process, played by shell scripts: no CLI, account or inference involved.
@MainActor @Suite(.serialized) struct ClaudeWarmTests {
    private static let answer = #"{"type":"result","is_error":false,"structured_output":{"action":"reply","value":"oi","target":""}}"#

    private func launch(_ script: String, argument: String = "") -> ClaudeLaunch {
        ClaudeLaunch(executable: "/bin/sh", arguments: ["-c", script, argument],
                     workspace: FileManager.default.temporaryDirectory, environment: ["PATH": "/usr/bin:/bin"])
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("flux-warm-\(UUID().uuidString)")
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    @Test func theRequestTravelsOnTheInputOnlyWhenTheProcessWaits() {
        #expect(ClaudeLaunch.arguments(message: nil, options: ["--verbose"]) == ["-p", "--input-format", "stream-json", "--verbose"])
        #expect(ClaudeLaunch.arguments(message: "Job: oi", options: ["--verbose"]) == ["-p", "Job: oi", "--verbose"])
    }

    @Test func nothingIsSentUntilTheRequestAndThenExactlyOnce() async throws {
        let received = temporaryFile()
        defer { try? FileManager.default.removeItem(at: received) }
        let plan = launch(#"while IFS= read -r line; do printf '%s\n' "$line" >> "$0"; done; printf '%s\n' '\#(Self.answer)'"#, argument: received.path)
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        try await Task.sleep(for: .milliseconds(300))
        #expect(warmer.holds(plan))
        #expect(!FileManager.default.fileExists(atPath: received.path))

        let text = "Job: diga \"olá\"\nsegunda linha"
        let result = try #require(try await warmer.answer(text, launch: plan, timeout: 10))
        #expect(try ClaudeConnection.decision(result, acted: false).value == "oi")
        let lines = try String(contentsOf: received, encoding: .utf8).split(whereSeparator: \.isNewline)
        #expect(lines.count == 1)
        let sent = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        let message = try #require(sent["message"] as? [String: Any])
        let content = try #require(message["content"] as? [[String: Any]])
        #expect(sent["type"] as? String == "user" && message["role"] as? String == "user")
        #expect(content.count == 1 && content[0]["text"] as? String == text)
    }

    @Test func eachProcessAnswersOneRequest() async throws {
        let plan = launch("read -r line; printf '%s\\n' \"$$\"")
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        let first = try #require(try await warmer.answer("um", launch: plan, timeout: 10))
        #expect(try await warmer.answer("dois", launch: plan, timeout: 10) == nil)
        warmer.prepare(plan)
        let second = try #require(try await warmer.answer("três", launch: plan, timeout: 10))
        #expect(first.stdout != second.stdout)

        let process = try ClaudeWarmProcess(plan)
        _ = try await process.submit("um", timeout: 10)
        await #expect(throws: ClaudeWarmError.self) { try await process.submit("dois", timeout: 10) }
    }

    @Test func outputBeforeTheRequestIsNeverItsAnswer() async throws {
        let plan = launch("printf '%s\\n' '\(Self.answer)'; read -r line; exit 0")
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        try await Task.sleep(for: .milliseconds(500))
        let result = try #require(try await warmer.answer("oi", launch: plan, timeout: 10))
        #expect(throws: TurnProblem.self) { try ClaudeConnection.decision(result, acted: false) }
    }

    @Test func otherSettingsEndTheWaitingProcess() async throws {
        let sonnet = launch("read -r line", argument: "sonnet"), haiku = launch("read -r line", argument: "haiku")
        let warmer = ClaudeWarmer()
        warmer.prepare(sonnet)
        let old = try #require(warmer.processID)
        warmer.prepare(sonnet)
        #expect(warmer.processID == old)
        warmer.prepare(haiku)
        #expect(warmer.holds(haiku) && !warmer.holds(sonnet))
        #expect(await eventually { !isAlive(old) })

        let current = try #require(warmer.processID)
        #expect(try await warmer.answer("oi", launch: sonnet, timeout: 10) == nil)
        #expect(await eventually { !isAlive(current) })
    }

    @Test func shutdownEndsTheWaitingProcess() async throws {
        let warmer = ClaudeWarmer()
        warmer.prepare(launch("read -r line"))
        let pid = try #require(warmer.processID)
        warmer.shutdown()
        #expect(warmer.processID == nil)
        #expect(await eventually { !isAlive(pid) })
    }

    @Test func withoutAReadyProcessTheRequestIsFreeToGoAnotherWay() async throws {
        let warmer = ClaudeWarmer()
        let missing = ClaudeLaunch(executable: "/nonexistent/claude", arguments: [], workspace: FileManager.default.temporaryDirectory, environment: [:])
        warmer.prepare(missing)
        #expect(try await warmer.answer("oi", launch: missing, timeout: 10) == nil)

        let dead = launch("exit 0")
        warmer.prepare(dead)
        #expect(await eventually { !warmer.holds(dead) })
        #expect(try await warmer.answer("oi", launch: dead, timeout: 10) == nil)
    }

    /// Nil is what lets the caller send the request again, so a delivered request must never give nil.
    @Test func aFailureAfterDeliveryIsFinal() async throws {
        let received = temporaryFile()
        defer { try? FileManager.default.removeItem(at: received) }
        let plan = launch("read -r line; echo x >> \"$0\"; exit 3", argument: received.path)
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        let result = try #require(try await warmer.answer("oi", launch: plan, timeout: 10))
        #expect(result.status == 3)
        #expect(throws: TurnProblem.self) { try ClaudeConnection.decision(result, acted: false) }
        #expect(try String(contentsOf: received, encoding: .utf8) == "x\n")
    }

    @Test func aProcessThatDiesHalfwayThroughTheRequestIsNotRetried() async throws {
        let plan = launch("head -c 10 > /dev/null; exit 0")
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        await #expect(throws: ClaudeWarmError.self) {
            try await warmer.answer(String(repeating: "a", count: 2_000_000), launch: plan, timeout: 10)
        }
    }

    @Test func stoppingTheTurnEndsItsProcess() async throws {
        let plan = launch("read -r line; exec sleep 30")
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        let pid = try #require(warmer.processID)
        let turn = Task { try await warmer.answer("oi", launch: plan, timeout: 60) }
        try await Task.sleep(for: .milliseconds(300))
        turn.cancel()
        await #expect(throws: CancellationError.self) { try await turn.value }
        #expect(await eventually { !isAlive(pid) })
    }

    @Test func aSilentProcessTimesOut() async throws {
        let plan = launch("read -r line; exec sleep 30")
        let warmer = ClaudeWarmer()
        warmer.prepare(plan)
        await #expect(throws: ProcessError.self) { try await warmer.answer("oi", launch: plan, timeout: 0.3) }
    }

    @Test func anOldProcessIsReplaced() async throws {
        let plan = launch("read -r line")
        let warmer = ClaudeWarmer(lifetime: .milliseconds(200))
        defer { warmer.shutdown() }
        warmer.prepare(plan)
        let first = try #require(warmer.processID)
        #expect(await eventually { warmer.processID != nil && warmer.processID != first })
        #expect(await eventually { !isAlive(first) })
    }

    @Test func nothingIsPreparedWithoutTheBridge() async {
        #expect(await !ClaudeBridgeProbe.answers(temporaryFile(), attempts: 2))
    }
}
