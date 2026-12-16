import Foundation
import Testing
@testable import Flux

/// Sharing usage data is a choice, and what is shared is only codes.
@Suite struct TelemetryTests {
    private final class Wire: @unchecked Sendable {
        var bodies: [Data] = []
        var answers: [Bool] = []
    }
    private let queue = DispatchQueue(label: "flux.telemetry.test")

    private func entry(_ event: Diagnostics.Event = .tool, operation: String = "click", turn: Int = 1) -> Diagnostics.Entry {
        .init(time: "2026-12-16T12:34:56.789Z", session: "log", turn: turn, build: 1_797_459_747, event: event, status: .failed,
              operation: operation, code: "no_field", ms: 120, count: 42)
    }

    private func outbox(_ wire: Wire, size: Int = 2, isOn: @escaping () -> Bool) -> TelemetryOutbox {
        TelemetryOutbox(queue: queue, session: "7DD596CF-0662-49CC-BD36-28D3F1FC1DA4", size: size, delay: 3_600, isOn: isOn) { body, done in
            wire.bodies.append(body)
            done(wire.answers.isEmpty ? true : wire.answers.removeFirst())
        }
    }

    @Test @MainActor func sharingIsOffUntilChosenAndMemoryIsOn() throws {
        let suite = "flux-telemetry-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fresh = AppSettings(defaults: defaults)
        #expect(!fresh.shareTelemetry && fresh.rememberThings && fresh.learnSkills)
        fresh.shareTelemetry = true
        #expect(AppSettings(defaults: defaults).shareTelemetry)
    }

    @Test func nothingIsHeldOrSentWhileOff() {
        let wire = Wire()
        queue.sync {
            let box = outbox(wire) { false }
            for _ in 0..<5 { box.add(entry()) }
            box.send()
        }
        queue.sync {}
        #expect(wire.bodies.isEmpty)
    }

    @Test func onlyCodesLeave() throws {
        let wire = Wire()
        queue.sync {
            let box = outbox(wire) { true }
            box.add(entry(.workspace, operation: "whatsapp"))
            box.add(entry(operation: "whatsapp"))
            box.add(entry(operation: "brave"))
        }
        let body = try #require(wire.bodies.first)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(sent.keys) == ["schema", "batch", "session", "version", "revision", "system", "events"])
        let events = try #require(sent["events"] as? [[String: Any]])
        #expect(events.count == 2 && events.allSatisfy { Set($0.keys) == ["turn", "event", "status", "operation", "code", "ms"] })
        #expect(events.map { $0["operation"] as? String } == ["chat", "browser"])
        let text = String(decoding: body, as: UTF8.self)
        for word in ["whatsapp", "brave", "2026", "1797459747", "count", NSUserName()] { #expect(!text.contains(word)) }
    }

    @Test func aBatchThatDidNotArriveGoesAgainAsItWas() throws {
        let wire = Wire()
        wire.answers = [false, true]
        let box = outbox(wire) { true }
        queue.sync { box.add(entry(turn: 1)); box.add(entry(turn: 2)) }
        queue.sync { box.add(entry(turn: 3)) }
        #expect(wire.bodies.count == 1)
        for _ in 0..<3 { queue.sync { box.send() } }
        let sent = try wire.bodies.map { try JSONDecoder().decode(Telemetry.Batch.self, from: $0) }
        #expect(sent.map { $0.events.map(\.turn) } == [[1, 2], [1, 2], [3]])
        #expect(sent[0].batch == sent[1].batch && sent[1].batch != sent[2].batch)
    }

    /// The last event can start a batch of its own just before the app quits.
    @Test func quittingWaitsForTheBatchOnItsWayAndSendsTheRest() {
        final class Slow: @unchecked Sendable { var done: [@Sendable (Bool) -> Void] = [] }
        let slow = Slow(), finished = DispatchSemaphore(value: 0)
        let box = TelemetryOutbox(queue: queue, session: "s", size: 2, delay: 3_600, isOn: { true }) { _, done in slow.done.append(done) }
        queue.sync { for turn in 1...3 { box.add(entry(turn: turn)) }; box.drain { finished.signal() } }
        #expect(slow.done.count == 1 && finished.wait(timeout: .now() + 0.05) == .timedOut)
        slow.done[0](true)
        queue.sync {}
        #expect(slow.done.count == 2)
        slow.done[1](true)
        #expect(finished.wait(timeout: .now() + 1) == .success)
    }

    @Test func theLaunchLineDoesNotTellTheVoiceFilterAndTimesAreBounded() {
        let launch = Diagnostics.Entry(time: "t", session: "s", turn: 0, build: 1, event: .launch, status: .ok, operation: "local",
                                       code: "profile", ms: 200_000_000, count: nil)
        #expect(Telemetry.event(from: launch)?.code == "none" && Telemetry.event(from: launch)?.ms == 86_400_000)
    }

    @Test func turningItOffDropsWhatWaited() {
        let wire = Wire()
        wire.answers = [false]
        let box = outbox(wire) { true }
        queue.sync { box.add(entry()); box.add(entry()); box.discard() }
        queue.sync { box.send() }
        #expect(wire.bodies.count == 1)
    }
}
