import Foundation
import Testing
@testable import Flux

/// The teaching indicator: visible whatever the settings or the main window, and the phrases its one action uses.
@MainActor
@Suite struct AgentSessionTeachingPillTests {
    @Test func aTeachingShowsThePillWhateverTheSettingsAre() {
        for persistent in [false, true] {
            for showHUD in [false, true] {
                for concealed in [false, true] {
                    let shown = PillVisibility.decide(session: false, busy: false, persistent: persistent, showHUD: showHUD,
                                                      consoleInFront: true, concealed: concealed, freshReply: false, teaching: true)
                    #expect(shown == .shown, "persistent \(persistent), HUD \(showHUD), concealed \(concealed)")
                }
            }
        }
    }

    @Test func withoutATeachingTheSettingsDecideAsBefore() {
        let hidden = PillVisibility.decide(session: false, busy: false, persistent: false, showHUD: true,
                                           consoleInFront: false, concealed: false, freshReply: false, teaching: false)
        #expect(hidden == .hidden)
    }

    @Test func theChipsDiscardUsesTheTeachingOnlyPhrases() {
        func isTeachCancel(_ text: String) -> Bool {
            if case .teachCancel? = AutomationOrders.read(text) { return true }
            return false
        }
        #expect(isTeachCancel("cancela o ensino"))
        #expect(isTeachCancel("cancel the teaching"))
    }
}
