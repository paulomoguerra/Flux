import Foundation
import Testing
@testable import Flux

/// How a job recovers from steps that change nothing, from a user who takes over, and from reads that keep coming back the same.
/// Every case is driven by fixed results, so the outcome never depends on the Mac.
@MainActor @Suite struct ActionRecoveryTests {
    private func press(_ label: String, row: Double = 1, weighty: Bool = false) -> ActionLedger.Action {
        ActionLedger.Action(tool: "press", args: ["row": .number(row)], app: "com.example.notas",
                            control: Toolbox.Row(role: "Button", label: label), weighty: weighty)!
    }

    // MARK: - Loops

    @Test func aStepThatChangesNothingTwiceIsALoopAndIsRefused() {
        var ledger = ActionLedger()
        let step = press("Atualizar")
        ledger.record(step, .failed)
        #expect(ledger.refusal(of: step) == nil, "one miss is not yet a loop")
        ledger.record(step, .failed)
        let text = ledger.refusal(of: step) ?? ""
        #expect(text.hasPrefix("Blocked"), "the refusal must read as a failure to the rest of the app")
        #expect(text.contains("loop"))
        #expect(text.contains("Do not repeat it"))
    }

    @Test func aLoopAllowsTwoDifferentWaysAndThenStops() {
        var ledger = ActionLedger()
        let stuck = press("Atualizar"), second = press("Recarregar", row: 2), third = press("Ajuda", row: 3), fourth = press("Mais", row: 4)
        ledger.record(stuck, .failed)
        ledger.record(stuck, .failed)
        #expect(ledger.refusal(of: second) == nil, "a different way is allowed while the loop is on")
        ledger.record(second, .failed)
        #expect(ledger.refusal(of: third) == nil, "the second different way is allowed too")
        ledger.record(third, .failed)
        #expect((ledger.refusal(of: fourth) ?? "").contains("three different ways"), "after two detours nothing new is tried")
        #expect((ledger.refusal(of: stuck) ?? "").contains("three different ways"))
    }

    @Test func aStepThatWorksEndsTheLoop() {
        var ledger = ActionLedger()
        let stuck = press("Atualizar")
        ledger.record(stuck, .failed)
        ledger.record(stuck, .failed)
        ledger.record(press("Recarregar", row: 2), .done)
        #expect(ledger.refusal(of: stuck) == nil)
    }

    @Test func aRefusalBeforeTheDriverIsNotCountedAsALoop() {
        var ledger = ActionLedger()
        let step = press("Salvar")
        for _ in 0..<4 { ledger.record(step, .refused) }
        #expect(ledger.refusal(of: step) == nil, "a stale row is answered by find, not by trying another way")
    }

    @Test func aScrollThatMovesNothingIsNotAnActionThatBlocksTheRest() {
        var ledger = ActionLedger()
        let scroll = ActionLedger.Action(tool: "scroll", args: ["direction": .string("down")], app: "com.example.notas",
                                         control: nil, weighty: false)!
        ledger.record(scroll, .refused)
        ledger.record(scroll, .refused)
        #expect(ledger.refusal(of: scroll) == nil, "scrolling is never refused by the loop rule")
    }

    // MARK: - Takeover

    @Test func aTakeoverStopsActionsUntilTheWindowIsReadAgain() {
        var ledger = ActionLedger()
        let typing = ActionLedger.Action(tool: "type_text", args: ["text": .string("oi")], app: "com.example.notas",
                                         control: Toolbox.Row(role: "TextArea", label: "Corpo"), weighty: false)!
        ledger.record(press("Atualizar"), .done)
        ledger.noteTakeover()
        #expect((ledger.refusal(of: typing) ?? "").contains("switched to another app"))
        ledger.noteFreshRead()
        #expect(ledger.refusal(of: typing) == nil, "after a fresh read the next step may be chosen again")
    }

    @Test func sendingIsHeldForTheWholeTurnAfterATakeover() {
        var ledger = ActionLedger()
        let send = press("Enviar", weighty: true)
        ledger.record(press("Atualizar"), .done)
        ledger.noteTakeover()
        ledger.noteFreshRead()
        #expect((ledger.refusal(of: send) ?? "").contains("took over"), "sending needs a new order from the user, read or not")
    }

    @Test func aReplyAfterAnUnsettledTakeoverIsNotTrusted() {
        var ledger = ActionLedger()
        ledger.record(press("Atualizar"), .done)
        ledger.noteTakeover()
        #expect(ledger.unconfirmed, "a reply must not claim work the user may have changed")
        ledger.noteFreshRead()
        #expect(!ledger.unconfirmed, "a fresh read settles it")
    }

    @Test func anUnguardedStepIsNotHeldByATakeover() {
        var ledger = ActionLedger()
        ledger.noteTakeover()
        let open = ActionLedger.Action(tool: "open_app", args: ["name": .string("Notas")], app: "", control: nil, weighty: false)!
        #expect(ledger.refusal(of: open) == nil)
    }

    // MARK: - Reads that keep coming back the same

    @Test func aReadingThatComesBackTheSameIsCountedInARow() {
        var ledger = ActionLedger()
        let counts = ["Window x: a", "Window x: a", "Window x: a", "Window x: b"].map { ledger.noteRead($0) }
        #expect(counts == [1, 2, 3, 1], "a changed reading starts again")
    }

    @Test func anActionResetsTheReadCount() {
        var ledger = ActionLedger()
        _ = ledger.noteRead("same")
        _ = ledger.noteRead("same")
        ledger.record(press("Atualizar"), .done)
        let after = ledger.noteRead("same")
        #expect(after == 1)
    }

    // MARK: - A check after the act

    @Test func aCheckAfterTheActCanLowerASuccessButNeverRaiseAFailure() {
        let delivered = ActionLedger.Delivery()
        #expect(ActionLedger.judge(ToolOutcome(text: "Copied.", check: .uncertain), delivered) == .uncertain)
        #expect(ActionLedger.judge(ToolOutcome(text: "Copied.", check: .done), delivered) == .done)
        #expect(ActionLedger.judge(ToolOutcome(text: "Pressed Tab.", check: .failed), delivered) == .failed)
        #expect(ActionLedger.judge(ToolOutcome(text: "Could not confirm the copy: x.", check: .done), delivered) != .done,
                "a failure stays a failure even when a check says all is well")
    }

    @Test func aNotConfirmedCopyIsNotRecordedAsDone() {
        var ledger = ActionLedger()
        let copy = ActionLedger.Action(tool: "press_keys", args: ["keys": .string("cmd+c")], app: "com.example.notas",
                                       control: nil, weighty: false)!
        ledger.record(copy, ActionLedger.judge(ToolOutcome(text: "Copied, but not confirmed: x.", check: .uncertain), .init()))
        #expect(!ledger.acted, "an unconfirmed copy is not a success")
        #expect(ledger.unconfirmed, "it leaves a doubt, so no reply may say it was copied")
    }
    // MARK: - A write held for a reading stays unconfirmed

    @Test func aWriteHeldForAReadingLeavesTheTurnUnconfirmedAndTheReturnAfterItBlocked() {
        var ledger = ActionLedger()
        let typing = ActionLedger.Action(tool: "type_text", args: ["text": .string("oi")], app: "com.example.notas",
                                         control: Toolbox.Row(role: "TextArea", label: "Corpo"), weighty: false)!
        let send = ActionLedger.Action(tool: "press_keys", args: ["keys": .string("return")], app: "com.example.notas",
                                       control: nil, weighty: false)!
        ledger.record(typing, .refused)
        #expect(ledger.unconfirmed, "a held write is not a success, so no reply may claim it")
        #expect(!ledger.acted)
        #expect((ledger.refusal(of: send) ?? "").hasPrefix("Blocked: the text was not written"), "no Return after a held text")
    }
}
