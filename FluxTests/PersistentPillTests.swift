import Foundation
import Testing
@testable import Flux

@Suite struct PersistentPillTests {
    private func decide(session: Bool = false, busy: Bool = false, persistent: Bool = true, showHUD: Bool = true,
                        console: Bool = false, concealed: Bool = false, fresh: Bool = false) -> PillVisibility {
        .decide(session: session, busy: busy, persistent: persistent, showHUD: showHUD, consoleInFront: console,
                concealed: concealed, freshReply: fresh)
    }

    @Test func staysAtRestUntilHiddenAndReturnsWithUse() {
        #expect(decide() == .shown)
        #expect(decide(console: true) == .shown)
        #expect(decide(concealed: true) == .hidden)
        #expect(decide(concealed: true, fresh: true) == .hidden)
        #expect(decide(busy: true, concealed: true) == .shown)
        #expect(decide(session: true, concealed: true) == .shown)
    }

    @Test func settingsTurnTheRestingPillOff() {
        #expect(decide(persistent: false) == .hidden)
        #expect(decide(showHUD: false) == .hidden)
        #expect(decide(busy: true, showHUD: false) == .hidden)
        #expect(decide(session: true, persistent: false, showHUD: false) == .shown)
    }

    @Test func withoutItAHeldKeyBehavesAsBefore() {
        #expect(decide(busy: true, persistent: false) == .shown)
        #expect(decide(persistent: false, fresh: true) == .lingering)
        #expect(decide(busy: true, persistent: false, console: true) == .hidden)
        #expect(decide(persistent: false, console: true, fresh: true) == .hidden)
    }

    @Test func restNeverClaimsToListen() {
        func text(_ phase: Phase, session: Bool, pt: Bool = true, feedback: TranscriptEntry? = nil) -> PillText {
            .display(phase: phase, hearing: "", request: "", stream: "", feedback: feedback, muted: false, session: session, pt: pt)
        }
        #expect(text(.idle, session: false) == PillText(heading: "Pronto", body: ""))
        #expect(text(.idle, session: false, pt: false).heading == "Ready")
        #expect(text(.listening, session: false).body == "Solte para enviar")
        #expect(text(.idle, session: true).heading == "Ouvindo")
        #expect(text(.speaking, session: false).heading == "Falando")
        #expect(text(.idle, session: false, feedback: .init(kind: .flux, text: "Dá 36.")).body == "Dá 36.")
    }

    @Test func stageFollowsWhatThereIsToSay() {
        #expect(PillStage.of(phase: .idle, session: false, hasReply: false) == .rest)
        #expect(PillStage.of(phase: .idle, session: false, hasReply: true) == .reply)
        #expect(PillStage.of(phase: .listening, session: false, hasReply: false) == .active)
        #expect(PillStage.of(phase: .idle, session: true, hasReply: false) == .active)
        #expect(PillStage.readingTime("Feito.") == 12)
        #expect(PillStage.readingTime(String(repeating: "a", count: 3000)) == 45)
    }

    /// The resting pill is much narrower than a session, so an edge has to survive both directions.
    @Test func keepsItsEdgeWhenTheSizeChanges() throws {
        let visible = CGRect(x: 0, y: 80, width: 1440, height: 790)
        let wide = CGRect(x: 1140, y: 90, width: 290, height: 44)
        let saved = PillPosition(frame: wide, visible: visible, display: 1)
        #expect(saved.frame(size: wide.size, visible: visible) == wide)
        let rest = saved.frame(size: CGSize(width: 150, height: 36), visible: visible)
        #expect(rest.maxX == 1430 && rest.minY == 90)
        let open = saved.frame(size: CGSize(width: 374, height: 260), visible: visible)
        #expect(open.maxX == 1430 && open.minY == 90 && visible.contains(open))
        let restored = try JSONDecoder().decode(PillPosition.self, from: JSONEncoder().encode(saved))
        #expect(restored == saved)
    }

    @Test func readsPositionsSavedBeforeEdges() throws {
        let old = Data(#"{"display":1,"horizontal":0.25,"vertical":0.5}"#.utf8)
        let position = try JSONDecoder().decode(PillPosition.self, from: old)
        let frame = position.frame(size: CGSize(width: 150, height: 36), visible: CGRect(x: 0, y: 0, width: 1400, height: 900))
        #expect(frame.minX == 350 && frame.maxY == 450)
    }
}
