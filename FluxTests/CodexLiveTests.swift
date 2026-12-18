import Foundation
import Testing
@testable import Flux

/// The Codex session driven by a scripted app-server: the test sees every request the session sends, and nothing reaches a model.
@MainActor @Suite(.serialized) struct CodexLiveTests {
    /// Answers the requests the session makes. Each turn ends with a decision, unless its prompt says SLOW, so a test can cancel it.
    private static let server = #"""
    import json, sys
    log = open(sys.argv[1], "a", buffering=1)
    threads = 0
    turns = 0
    def send(obj):
        sys.stdout.write(json.dumps(obj) + "\n")
        sys.stdout.flush()
    for raw in sys.stdin:
        message = json.loads(raw)
        if "id" not in message:
            continue
        method = message.get("method")
        params = message.get("params") or {}
        log.write(json.dumps({"method": method, "params": params}) + "\n")
        rid = message["id"]
        if method == "account/read":
            send({"id": rid, "result": {"account": {"type": "chatgpt"}}})
        elif method == "thread/start":
            threads += 1
            send({"id": rid, "result": {"model": params.get("model"), "thread": {"id": "thread-%d" % threads}}})
        elif method == "turn/start":
            turns += 1
            turn_id = "turn-%d" % turns
            send({"id": rid, "result": {"turn": {"id": turn_id}}})
            if "SLOW" not in params["input"][0]["text"]:
                decision = json.dumps({"action": "reply", "value": "ok", "target": ""})
                send({"method": "item/completed", "params": {"threadId": params["threadId"], "turnId": turn_id, "item": {"type": "agentMessage", "text": decision}}})
                send({"method": "turn/completed", "params": {"threadId": params["threadId"], "turn": {"id": turn_id, "status": "completed"}}})
        else:
            send({"id": rid, "result": {}})
    """#

    private struct Fixture {
        let script: URL
        let log: URL
        let workspace: URL
    }

    private func fixture() throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flux-codex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("server.py")
        try Self.server.write(to: script, atomically: true, encoding: .utf8)
        return Fixture(script: script, log: folder.appendingPathComponent("requests.jsonl"), workspace: folder)
    }

    private func session(_ fixture: Fixture) async -> CodexSession {
        let codex = CodexSession(toolbox: Toolbox(), executable: "/usr/bin/python3", prefix: [fixture.script.path, fixture.log.path])
        codex.configure(enabled: true, workspace: fixture.workspace, model: .terra)
        for _ in 0..<250 where codex.state != .ready { try? await Task.sleep(for: .milliseconds(20)) }
        return codex
    }

    private func requests(_ log: URL) -> [(method: String, params: [String: Any])] {
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let method = object["method"] as? String else { return nil }
            return (method, object["params"] as? [String: Any] ?? [:])
        }
    }

    private func count(_ log: URL, _ method: String) -> Int {
        requests(log).filter { $0.method == method }.count
    }

    /// The text of each turn sent, in order.
    private func turnTexts(_ log: URL) -> [String] {
        requests(log).filter { $0.method == "turn/start" }.compactMap { request in
            ((request.params["input"] as? [[String: Any]])?.first)?["text"] as? String
        }
    }

    /// The thread each turn ran on, in order.
    private func turnThreadIDs(_ log: URL) -> [String] {
        requests(log).filter { $0.method == "turn/start" }.compactMap { $0.params["threadId"] as? String }
    }

    /// The thread of each unsubscribe sent, in order.
    private func unsubscribed(_ log: URL) -> [String] {
        requests(log).filter { $0.method == "thread/unsubscribe" }.compactMap { $0.params["threadId"] as? String }
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    @Test func aCleanThreadServesTheNextTurnWithoutANewStart() async throws {
        let fixture = try fixture()
        let codex = await session(fixture)
        _ = try await codex.decide("primeira", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        _ = try await codex.decide("segunda", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        #expect(count(fixture.log, "thread/start") == 1)
        let texts = turnTexts(fixture.log)
        #expect(texts.count == 2)
        #expect(texts.first?.contains("ABERTURA") == true && texts.first?.contains("primeira") == true)
        #expect(texts.last?.contains("ABERTURA") == false && texts.last?.contains("segunda") == true)
    }

    @Test func aTurnThatMayNotKeepItsThreadRunsOnAThreadOfItsOwn() async throws {
        let fixture = try fixture()
        let codex = await session(fixture)
        _ = try await codex.decide("uma", opening: "ABERTURA", scope: "a", effort: .low, keep: false)
        _ = try await codex.decide("duas", opening: "ABERTURA", scope: "a", effort: .low, keep: false)
        // Retirement is sent in the background after each turn, so the test waits for both unsubscribes before it looks.
        #expect(await eventually { self.unsubscribed(fixture.log).count == 2 })
        // Two threads were started, one per turn, and each turn ran on a thread of its own, never a reused one.
        #expect(count(fixture.log, "thread/start") == 2)
        let turnThreads = turnThreadIDs(fixture.log)
        #expect(turnThreads.count == 2 && Set(turnThreads).count == 2)
        // Each thread that ran was the one retired, so both retirements are genuine.
        #expect(Set(unsubscribed(fixture.log)) == Set(turnThreads))
        // Each turn starts from the opening, because no earlier turn is kept on its thread.
        #expect(turnTexts(fixture.log).allSatisfy { $0.contains("ABERTURA") })
    }

    @Test func aCancelledTurnIsInterruptedAndTheNextTurnStartsAFreshThread() async throws {
        let fixture = try fixture()
        let codex = await session(fixture)
        _ = try await codex.decide("antes", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        let slow = Task { try await codex.decide("SLOW", opening: "ABERTURA", scope: "a", effort: .low, keep: true) }
        #expect(await eventually { self.count(fixture.log, "turn/start") == 2 })
        slow.cancel()
        _ = try? await slow.value
        #expect(await eventually { self.count(fixture.log, "turn/interrupt") == 1 })
        _ = try await codex.decide("depois", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        #expect(count(fixture.log, "thread/start") == 2)
        let texts = turnTexts(fixture.log)
        #expect(texts.last?.contains("ABERTURA") == true && texts.last?.contains("depois") == true)
    }

    @Test func cancellingWhileIdleSendsNothing() async throws {
        let fixture = try fixture()
        let codex = await session(fixture)
        _ = try await codex.decide("uma", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        let before = requests(fixture.log).count
        codex.cancelActiveTurn()
        try await Task.sleep(for: .milliseconds(200))
        #expect(requests(fixture.log).count == before)
    }

    @Test func forgettingTheThreadOpensTheNextTurnAgain() async throws {
        let fixture = try fixture()
        let codex = await session(fixture)
        _ = try await codex.decide("uma", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        codex.forgetThread()
        _ = try await codex.decide("duas", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        #expect(count(fixture.log, "thread/start") == 2)
        #expect(turnTexts(fixture.log).last?.contains("ABERTURA") == true)
    }

    @Test func aChangedScopeNeverReusesTheThread() async throws {
        let fixture = try fixture()
        let codex = await session(fixture)
        _ = try await codex.decide("uma", opening: "ABERTURA", scope: "a", effort: .low, keep: true)
        _ = try await codex.decide("duas", opening: "ABERTURA", scope: "b", effort: .low, keep: true)
        #expect(count(fixture.log, "thread/start") == 2)
    }
}
