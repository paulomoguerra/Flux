import Foundation
import Testing
@testable import Flux

@Suite struct T3ComposerTests {
    private let field = Screen.Control(row: 5, role: "TextArea", label: "Message Practice", value: "Ativa as automações.",
                                      frame: CGRect(x: 100, y: 200, width: 600, height: 60))

    @Test(arguments: ["Envia.", "Agora envia", "Pode enviar", "Enviar mensagem", "Manda isso", "Clica em enviar",
                      "Aperta a setinha pra cima", "Clica na seta para cima", "Click the up arrow", "Send it"])
    func explicitSend(_ words: String) {
        #expect(T3Composer.requestsSend(words))
    }

    @Test(arguments: ["Não envia.", "Já enviou?", "Não clica na seta pra cima", "Envia pra Ana", "Clica na seta pra baixo",
                      "Rola para cima", "Escreve envia", "Como eu envio?", "Dá pra enviar?", "“Envia”", "Para", "Envia e apaga"])
    func unrelatedSpeechDoesNotSend(_ words: String) {
        #expect(!T3Composer.requestsSend(words))
    }

    private func button(_ label: String, y: CGFloat = 284, enabled: Bool = true) -> Screen.Control {
        .init(row: 6, role: "Button", label: label, frame: CGRect(x: 664, y: y, width: 36, height: 36), isEnabled: enabled)
    }

    @Test func arrowDependsOnWhatItWillDo() {
        for (label, kind) in [("Submit message", T3Composer.Action.send), ("Queue message", .queue),
                              ("Steer message", .steer), ("Enviar mensagem", .send), ("Enfileirar mensagem", .queue),
                              ("Direcionar com a mensagem", .steer)] {
            let view = Screen(controls: [field, button("Start voice input"), button("Stop generation"), button(label)])
            #expect(T3Composer.button(in: view, beside: field)?.1 == kind)
        }
    }

    @Test func unrelatedDisabledAndDuplicateButtonsAreExcluded() {
        let send = button("Send message")
        for controls in [[button("Stop generation")], [button("Start voice input")], [button("Send now")],
                         [button("Send message", y: 10)], [button("Submit message", enabled: false)], [send, send]] {
            #expect(T3Composer.button(in: Screen(controls: controls), beside: field) == nil)
        }
    }

    @Test func twoThreadsWithTheSameTitleAreDifferentDrafts() throws {
        let window = Toolbox.Target(pid: 44, windowID: 2, appName: "T3 Code (Nightly)", bundleID: "com.t3tools.t3code")
        let view = Screen(title: "Same name", documentID: 11, controls: [field])
        var other = view
        other.documentID = 12
        let a = try #require(ChatContext.editor(in: view, window: window))
        let b = try #require(ChatContext.editor(in: other, window: window))
        #expect(!a.0.matches(b.0))
    }

    /// A draft left in the field used to be reported as "the chat changed", once for each new dictation.
    @Test @MainActor func aDraftAlreadyThereIsNamedAsTheReason() throws {
        let occupied = try #require(SystemTurn.obstacle(to: "Outro texto", over: "Ativa as automações.", pt: true))
        #expect(occupied.contains("Já há um texto") && !occupied.contains("mudou"))
        #expect(Diagnostics.reason(occupied) == "busy")
        #expect(SystemTurn.obstacle(to: "Other text", over: "Draft", pt: false).map(Diagnostics.reason) == "busy")
        #expect(SystemTurn.obstacle(to: "Uma linha\noutra", over: "", pt: false)?.contains("line break") == true)
        #expect(SystemTurn.obstacle(to: "Outro texto", over: "", pt: true) == nil)
    }
}
