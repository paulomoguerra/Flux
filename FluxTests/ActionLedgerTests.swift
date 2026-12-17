import Foundation
import Testing
@testable import Flux

@MainActor @Suite struct ActionLedgerTests {
    private func action(_ tool: String, _ args: [String: JSONValue] = [:], on label: String? = nil, role: String = "Button",
                        weighty: Bool = false, app: String = "net.whatsapp.WhatsApp") -> ActionLedger.Action {
        ActionLedger.Action(tool: tool, args: args, app: app, control: label.map { Toolbox.Row(role: role, label: $0) }, weighty: weighty)!
    }
    private func press(_ label: String, row: Double = 1, weighty: Bool = false) -> ActionLedger.Action {
        action("press", ["row": .number(row)], on: label, weighty: weighty)
    }
    private func type(_ text: String, in field: String? = nil) -> ActionLedger.Action {
        action("type_text", ["text": .string(text)], on: field, role: "TextArea")
    }
    private func keys(_ keys: String, app: String = "net.whatsapp.WhatsApp") -> ActionLedger.Action {
        action("press_keys", ["keys": .string(keys)], app: app)
    }
    private func judge(_ text: String, _ replies: [[String: Any]] = []) -> ActionLedger.Result {
        var delivery = ActionLedger.Delivery()
        replies.forEach { delivery.note($0) }
        return ActionLedger.judge(ToolOutcome(text: text), delivery)
    }
    private let lost: [String: Any] = ["flux_error": "cua-driver did not answer", "flux_lost": true]
    private let refused: [String: Any] = ["status": "refused", "message": "no"]

    // MARK: - What happened

    @Test func aLostAnswerIsNotARefusal() {
        #expect(judge("Could not press it: cua-driver did not answer.", [lost]) == .uncertain)
        #expect(judge("Could not press it: no.", [refused]) == .failed)
        #expect(judge("Could not press it: no.", [refused, lost]) == .uncertain)
        #expect(judge("Pressed \"Enviar\".", [refused, ["effect": "unverifiable"]]) == .done)
        #expect(judge("Pressed \"Enviar\".", [["code": "delivery_failed"]]) == .uncertain)
        #expect(judge("Could not type: x.", [["flux_error": "x", "hint": "The text partly landed."]]) == .uncertain)
    }

    @Test func anAcceptedButUnverifiableKeyIsNotInDoubt() {
        let escalation: [String: Any] = ["recommended": "foreground", "reason": "effect_unconfirmed"]
        #expect(judge("Pressed tab.", [["effect": "unverifiable"]]) == .done)
        #expect(judge("Pressed tab.", [["effect": "unverifiable", "escalation": escalation]]) == .done)
        #expect(judge("Could not type: x.", [["effect": "unverifiable", "error": "x", "flux_lost": true]]) == .uncertain)
    }

    @Test func halfATextIsInDoubtAndAStopBeforeAnythingIsNot() {
        #expect(judge("Could not type all of it: no.", [[:], refused]) == .uncertain)
        #expect(judge("Stopped by the user.", [[:]]) == .uncertain)
        #expect(judge("Stopped by the user.") == .refused)
        #expect(judge("Blocked: this action was not requested.") == .refused)
    }

    @Test func scrollingIsJudgedByWhatWasSeen() {
        func judge(_ page: PageViewport.Feedback) -> ActionLedger.Result { ActionLedger.judge(page.outcome, .init()) }
        #expect(judge(.moved(down: true)) == .done)
        #expect(judge(.stationary(down: true)) == .still)
        #expect(judge(.uncertain) == .uncertain)
        #expect(judge(.refused) == .failed)
        #expect(ActionLedger.judge(ChatViewport.Feedback.unverified.outcome, .init()) == .uncertain)
        #expect(ActionLedger.judge(ChatViewport.Feedback.latest.outcome, .init()) == .done)
    }

    // MARK: - Nothing uncertain is repeated

    @Test func aNewRowNumberDoesNotHideARepeat() {
        var ledger = ActionLedger()
        ledger.record(press("Enviar", row: 7, weighty: true), .uncertain)
        #expect(ledger.refusal(of: press("Enviar", row: 31, weighty: true)).map(Toolbox.isFailure) == true)
        #expect(ledger.refusal(of: action("double_click", on: "ENVIAR", weighty: true)) != nil)
        #expect(ledger.refusal(of: press("Anexar")) == nil)
    }

    @Test func anUncertainSendIsNotTriedAnotherWay() {
        var ledger = ActionLedger()
        ledger.record(press("Enviar", weighty: true), .uncertain)
        #expect(ledger.refusal(of: keys("enter")) != nil)
        #expect(ledger.refusal(of: keys("cmd+return")) != nil)
        #expect(ledger.refusal(of: keys("tab")) == nil)
        #expect(ledger.refusal(of: keys("return", app: "com.apple.Notes")) == nil)
        ledger.record(press("Anexar"), .done)
        #expect(ledger.refusal(of: keys("return")) != nil)
        #expect(ledger.unconfirmed)
    }

    @Test func uncertainTextIsNeitherTypedAgainNorSent() {
        var ledger = ActionLedger()
        ledger.record(type("Chego às oito, tudo bem?"), .uncertain)
        #expect(ledger.refusal(of: type("chego as oito, tudo bem?", in: "Mensagem")) != nil)
        #expect(ledger.refusal(of: type("tudo bem?")) != nil)
        #expect(ledger.refusal(of: type("Outra coisa")) == nil)
        #expect(ledger.refusal(of: keys("return")) != nil)
        #expect(ledger.unconfirmed)
    }

    @Test func seeingTheTextInTheFieldSettlesItWithoutAllowingARepeat() {
        var ledger = ActionLedger()
        ledger.record(type("Chego às oito"), .uncertain)
        ledger.saw(fields: ["Chego às"], app: "net.whatsapp.WhatsApp")
        ledger.saw(fields: ["Chego às oito"], app: "com.apple.Notes")
        #expect(ledger.unconfirmed)
        ledger.saw(fields: ["", "Chego às oito"], app: "net.whatsapp.WhatsApp")
        #expect(!ledger.unconfirmed)
        #expect(ledger.refusal(of: type("Chego às oito")) != nil)
        #expect(ledger.refusal(of: keys("return")) == nil)
    }

    /// A small model aimed at a row that was no field, was refused, and pressed Return all the same: whatever was in the field would go out.
    @Test(arguments: [ActionLedger.Result.refused, .failed]) func textThatWasNotWrittenIsNotSent(result: ActionLedger.Result) {
        var ledger = ActionLedger()
        ledger.record(type("Chego às oito"), result)
        for send in [keys("return"), keys("ctrl+m"), press("Enviar", weighty: true)] {
            #expect(ledger.refusal(of: send).map(Toolbox.isFailure) == true)
        }
        // Looking for the field, writing again and other apps stay open.
        for step in [press("Mensagem"), keys("tab"), type("Chego às oito", in: "Mensagem"), keys("return", app: "com.apple.Notes")] {
            #expect(ledger.refusal(of: step) == nil)
        }
        ledger.record(press("Anexar"), .done)
        #expect(ledger.refusal(of: keys("return")) != nil)
        var doubtful = ledger
        ledger.record(type("Chego às oito", in: "Mensagem"), .done)
        #expect(ledger.refusal(of: keys("return")) == nil)

        // Written the second time without an answer: from then on it is the doubt that decides, until the text is seen.
        doubtful.record(type("Chego às oito", in: "Mensagem"), .uncertain)
        #expect(doubtful.refusal(of: keys("return")) != nil)
        doubtful.saw(fields: ["Chego às oito"], app: "net.whatsapp.WhatsApp")
        #expect(doubtful.refusal(of: keys("return")) == nil)
    }

    // MARK: - What stays allowed

    @Test func successfulStepsMayBeRepeated() {
        var ledger = ActionLedger()
        for step in [press("7"), keys("tab"), press("Apagar", weighty: true), type("oi")] {
            for _ in 0..<5 {
                #expect(ledger.refusal(of: step) == nil)
                ledger.record(step, .done)
            }
        }
        #expect(!ledger.unconfirmed)
    }

    @Test func scrollingIsNeverBlocked() {
        var ledger = ActionLedger()
        let down = action("scroll", ["direction": .string("down")])
        for result in [ActionLedger.Result.uncertain, .failed, .failed, .failed, .still] {
            ledger.record(down, result)
            #expect(ledger.refusal(of: down) == nil)
            #expect(ledger.unconfirmed)
        }
        ledger.record(down, .done)
        #expect(!ledger.unconfirmed)
        ledger.record(down, .still)
        #expect(!ledger.unconfirmed)
    }

    @Test func aNewRequestStartsClean() {
        var ledger = ActionLedger()
        let turn = ledger.turn
        ledger.record(press("Enviar", weighty: true), .uncertain)
        ledger.reset()
        #expect(ledger.refusal(of: press("Enviar", weighty: true)) == nil)
        #expect(!ledger.unconfirmed)
        #expect(ledger.turn != turn)
    }

    // MARK: - No progress, and what the model may claim

    @Test func theSameFailureTwiceIsEnoughUntilSomethingChanges() {
        var ledger = ActionLedger()
        let save = press("Salvar")
        ledger.record(save, .failed)
        #expect(ledger.refusal(of: save) == nil)
        ledger.record(save, .failed)
        #expect(ledger.refusal(of: save) != nil)
        ledger.record(action("scroll", ["direction": .string("down")]), .done)
        #expect(ledger.refusal(of: save) != nil)
        ledger.record(press("Editar"), .done)
        #expect(ledger.refusal(of: save) == nil)
    }

    @Test func aKnownRefusalMayBeToldButNotDressedUp() {
        for said in ["Não há um projeto chamado Sorveteria no T3 Code.", "Não consegui marcar: o Flux não pode usar o calendário.", "Em qual projeto?", "There is no agent called Windsurf."] {
            #expect(Agent.admitsFailure(said), "\(said)")
        }
        for said in ["Dentista na agenda para amanhã.", "Abri a thread.", "Thread lançada na Padaria.", "Lancei a thread no Codex. Quer mais alguma coisa?", "A thread está aberta no Codex. Algo mais?"] { #expect(!Agent.admitsFailure(said), "\(said)") }
        for said in ["Lancei a thread no Codex.", "A thread foi lançada no Codex.", "Started the thread."] { #expect(Agent.claimsAction(said), "\(said)") }
        #expect(Agent.asksToRecord("lança uma thread no Codex pra revisar os testes"))
        let event = ActionLedger.Action(tool: "calendar_add", args: ["title": .string("x")], app: "", control: nil, weighty: false)!
        var ledger = ActionLedger()
        ledger.record(event, .refused)
        #expect(ledger.unconfirmed && ledger.onlyTurnedDown)
        ledger.record(press("Enviar", weighty: true), .failed)
        #expect(!ledger.onlyTurnedDown)
        var lost = ActionLedger()
        lost.record(event, .uncertain)
        #expect(!lost.onlyTurnedDown)
    }

    @Test func staleRowsAreNotCountedAsFailures() {
        var ledger = ActionLedger()
        for _ in 0..<4 { ledger.record(press("Salvar"), .refused) }
        #expect(ledger.refusal(of: press("Salvar")) == nil)
        #expect(ledger.unconfirmed)
    }

    @Test func onlyASuccessOfTheSameKindMakesUpForAFailure() {
        var ledger = ActionLedger()
        ledger.record(press("Enviar", weighty: true), .failed)
        ledger.record(press("Anexar"), .done)
        #expect(ledger.unconfirmed)
        ledger.record(keys("return"), .done)
        #expect(!ledger.unconfirmed)

        ledger.record(type("oi"), .failed)
        ledger.record(action("press", on: "Mensagem", role: "TextArea"), .done)
        #expect(ledger.unconfirmed)
        ledger.record(type("oi", in: "Mensagem"), .done)
        #expect(!ledger.unconfirmed)
    }

    @Test func checkedFlowsHandleTheirOwnFailuresButTheirDoubtsHoldForABrain() {
        var ledger = ActionLedger()
        ledger.record(press("Pausar"), .failed, ordered: true)
        #expect(!ledger.unconfirmed)
        ledger.record(press("Enviar", weighty: true), .uncertain, ordered: true)
        #expect(ledger.unconfirmed)
        #expect(ledger.refusal(of: keys("return")) != nil)

        var written = ActionLedger()
        written.record(type("oi"), .refused, ordered: true)
        #expect(written.refusal(of: keys("return")) == nil)
    }

    // MARK: - Through the toolbox, without reaching any app

    @Test func readingIsNotAnAction() {
        for tool in ["find", "look", "delegate", "system"] {
            #expect(ActionLedger.Action(tool: tool, args: [:], app: "", control: nil, weighty: false) == nil)
        }
    }

    @Test func theToolboxRemembersUntilTheNextRequest() async {
        let toolbox = Toolbox()
        toolbox.startTask("aperta salvar")
        #expect(!toolbox.unconfirmedAction)
        // No window and no rows: refused before the driver.
        _ = await toolbox.execute("press", ["row": .number(3)])
        #expect(toolbox.unconfirmedAction)
        toolbox.startTask("aperta salvar")
        #expect(!toolbox.unconfirmedAction)
    }

    @Test func theToolboxDoesNotPressReturnAfterARefusedText() async {
        let toolbox = Toolbox()
        toolbox.startTask("manda oi pra Ana")
        _ = await toolbox.execute("type_text", ["text": .string("oi"), "row": .number(3)])
        // The row does not exist, so even let through, no key reaches any app.
        let enter: [String: JSONValue] = ["keys": .string("return"), "row": .number(3)]
        let sent = await toolbox.execute("press_keys", enter)
        #expect(sent.text.hasPrefix("Blocked: the text was not written"))
        toolbox.startTask("aperta enter")
        #expect(await toolbox.execute("press_keys", enter).text == "That row is no longer available.")
    }
}
