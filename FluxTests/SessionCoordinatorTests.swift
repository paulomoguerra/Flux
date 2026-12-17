import Testing
import Foundation
@testable import Flux

@Suite struct SessionCoordinatorTests {
    private func page(pid: Int = 80, window: Int = 10, url: String = "https://example.org/article",
                      text: String = "A nova versão permite que a Siri procure uma imagem no texto selecionado.") throws -> ReadingSession.Document {
        let content: [[String:Any]] = [
            ["element_index":0, "role":"AXWindow"],
            ["element_index":1, "role":"AXStaticText", "value":"A bookmark outside the article", "parent_index":0],
            ["element_index":2, "role":"AXWebArea", "title":"Notícias", "url":url, "parent_index":0],
            ["element_index":3, "role":"AXStaticText", "value":"A empresa lançou uma nova versão de testes com várias novidades para dispositivos.", "parent_index":2],
            ["element_index":4, "role":"AXTextField", "value":"PRIVATE-FIELD-9", "parent_index":2],
            ["element_index":5, "role":"AXStaticText", "value":"Contents of an editable form field", "parent_index":4],
            ["element_index":6, "role":"AXStaticText", "value":text, "parent_index":2],
            ["element_index":7, "role":"AXStaticText", "value":"password: private-test-marker", "parent_index":2],
            ["element_index":8, "role":"AXWebArea", "url":"https://example.com/ad", "parent_index":2],
            ["element_index":9, "role":"AXStaticText", "value":"Tracker and ad in another document", "parent_index":8]
        ]
        return try #require(ReadingSession.Document(pid: pid, windowID: window, snapshot: ["pid":pid,"window_id":window,"elements":content]))
    }

    @Test func articleFollowUpUsesTheFreshPassageAndLeavesOutPrivateUI() throws {
        var reading = ReadingSession()
        let scope = "codex/private"
        let question = "Me fala mais sobre o que tem na Siri."
        #expect(reading.question(question, scope: scope) == nil)
        #expect(reading.question("Sobre o que é essa matéria?", scope: scope) == .current)
        let didBind = reading.bind(try page(), request: .current, scope: scope)
        #expect(didBind)
        #expect(reading.question(question, scope: scope) == .followUp)
        #expect(reading.question("E a Siri?", scope: scope) == .followUp)
        #expect(reading.question("Escreve pra ela que a matéria saiu.", scope: scope) == nil)
        #expect(reading.question("Me fala mais e envia a matéria.", scope: scope) == nil)
        let updated = try page(text: "A Siri consegue buscar uma imagem sem alternar de aplicativo.")
        let didRefresh = reading.bind(updated, request: .followUp, scope: scope)
        #expect(didRefresh)
        let excerpt = updated.excerpts(for: question, limit: 80)
        #expect(excerpt.contains("Siri consegue") && excerpt.count <= 80)
        let all = updated.excerpts(for: question)
        for secret in ["bookmark", "editable", "PRIVATE", "private-test", "Tracker", "example.org"] {
            #expect(!all.contains(secret))
        }
    }

    @Test func oldPageIsNeverCarriedAcrossNavigationOrProviders() throws {
        let start = Date()
        var session = ReadingSession()
        let first = try page()
        let started = session.bind(first, request: .current, scope: "a", now: start)
        #expect(started)
        #expect(session.question("Me fala mais", scope: "b") == nil)
        #expect(session.question("Me fala mais", scope: "a", now: start.addingTimeInterval(301)) == nil)
        let rejectedNavigation = !session.bind(try page(url: "https://example.org/other"), request: .followUp, scope: "a")
        #expect(rejectedNavigation)
        #expect(session.question("Me fala mais", scope: "a") == nil)
        let restarted = session.bind(first, request: .current, scope: "a")
        #expect(restarted)
        let rejectedWindow = !session.bind(try page(window: 11), request: .followUp, scope: "a")
        #expect(rejectedWindow)
        let rebound = session.bind(first, request: .current, scope: "a")
        #expect(rebound)
        session.clear()
        let rejectedAfterReset = !session.bind(first, request: .followUp, scope: "a")
        #expect(rejectedAfterReset)
    }

    @Test @MainActor func aStoppedWorkerCannotActInANewTurn() {
        let bridge = BridgeServer(toolbox: Toolbox())
        let id = bridge.launchID
        #expect(!bridge.permitsTool(launch: id))
        bridge.isOpen = true
        #expect(bridge.permitsTool(launch: id))
        bridge.shut()
        bridge.isOpen = true
        #expect(!bridge.permitsTool(launch: id))
        #expect(!bridge.permitsTool(launch: nil))
        #expect(bridge.permitsTool(launch: bridge.launchID))
        bridge.answersOnly = true
        #expect(!bridge.permitsTool(launch: bridge.launchID))
        bridge.shut()
    }

    /// Calls arrive over a socket, outside the turn's task, and were logged as turn 0.
    @Test @MainActor func aCallThroughTheBridgeBelongsToTheTurnThatOpenedIt() async {
        let bridge = BridgeServer(toolbox: Toolbox())
        var turns: [Int] = []
        bridge.onCall = { _, _ in turns.append(Diagnostics.turn) }
        for turn in [7, 8] {
            Diagnostics.$turn.withValue(turn) { bridge.isOpen = true }
            // No such row: refused before any app is reached.
            _ = await bridge.handle(.init(method: "POST", path: "/call", headers: ["x-flux-token": bridge.token, "x-flux-launch": bridge.launchID],
                                          body: Data(#"{"name":"press","arguments":{"row":3}}"#.utf8)))
            bridge.isOpen = false
        }
        #expect(turns == [7, 8])
    }

    @Test func anUnverifiedSendIsNeverRetriedAsReturn() {
        var delivery = ActionLedger.Delivery()
        let response: [String: Any] = ["effect":"unverifiable","escalation":["target":"foreground","reason":"effect_unconfirmed"]]
        delivery.note(response)
        #expect(!response.wantsForeground)
        let click = ActionLedger.Action(kind:.commit, app:"WhatsApp", target:"Enviar")
        let action = ActionLedger.judge(ToolOutcome(text:"Pressed."), delivery, action:click)
        #expect(action == .uncertain)
        var ledger = ActionLedger()
        ledger.record(click, action)
        #expect(ledger.refusal(of: .init(kind:.commit, app:"WhatsApp", target:"return")) != nil)
        #expect(Toolbox.isFailure("Stopped by the user."))
    }

    @Test @MainActor func readingAloneCannotJustifyAnActionClaim() async {
        let tools = Toolbox()
        tools.startTask("Clica em Enviar")
        _ = await tools.execute("find", [:])
        for claim in ["Enviei.", "Pronto!", "Já cliquei em Enviar.", "A mensagem foi enviada.", "I clicked Send."] {
            #expect(tools.unsupportedClaim(claim, for: tools.request))
        }
        #expect(!tools.unsupportedClaim("Não consegui enviar.", for: tools.request))
        #expect(!tools.unsupportedClaim("Enviei.", for: "O que você fez?"))
    }

    @Test @MainActor func exhaustedModelDoesNotSucceedOrStoreAnUnansweredRequest() async {
        let agent = Agent(ollama: OllamaClient(), toolbox: Toolbox())
        agent.note("Qual a sua cor?", "Azul")
        let before = agent.history
        do {
            _ = try await agent.respond(to: "Clica em Salvar", system: "Test", config: BrainConfig(model:"unused", maxSteps:0))
            Issue.record("A turn with zero tool allowance did not report an error.")
        } catch AgentStop.unverified {
        } catch { Issue.record("Unexpected failure \(error)") }
        #expect(agent.history == before)
    }
}
