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

    /// The session was closed right after dictating and opened again: "envia" had nothing to send, and Flux kept asking for "envia".
    @Test func aDictatedDraftOutlivesTheSession() throws {
        let window = Toolbox.Target(pid: 44, windowID: 2, appName: "T3 Code (Nightly)", bundleID: "com.t3tools.t3code")
        let view = Screen(title: "Practice", documentID: 11, controls: [field])
        let anchor = try #require(ChatContext.editor(in: view, window: window)).0
        var context = ChatContext(waitingForText: anchor, draft: .init(anchor: anchor, text: field.value), opened: anchor, playback: ("Toca", Date()))
        context.endSession()
        #expect(context.draft?.text == field.value && context.draft?.anchor == anchor)
        #expect(context.waitingForText == nil && context.opened == nil && context.playback == nil)
    }

    @Test func aMessageToSomeoneDoesNotOutliveTheSession() {
        let window = Toolbox.Target(pid: 45, windowID: 3, appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp")
        let anchor = ChatContext.Anchor(window: window, title: "Ana Souza", field: "Compor mensagem", date: Date())
        var context = ChatContext(draft: .init(anchor: anchor, text: "Chego às 10"))
        context.endSession()
        #expect(context.draft == nil)
    }
}

@Suite struct T3ThreadTests {
    private let thread = "cf42ecd6-98de-4c6c-af29-1f8ce0438413"

    @Test func findsTheConversationOnScreenAndOnlyOnThisMac() {
        #expect(T3Thread.id(in: "t3code://app/#/here/\(thread)", environment: "here") == thread)
        #expect(T3Thread.id(in: "t3code://app/#/here/\(thread)?panel=files", environment: "here") == thread)
        #expect(T3Thread.id(in: "t3code://app/#/here/mcp%3Alaunch%3A137ede5f", environment: "here") == "mcp:launch:137ede5f")
        for address in ["t3code://app/#/elsewhere/\(thread)", "t3code://app/#/draft/\(thread)", "t3code://app/#/settings", "t3code://app/#/here", "https://evil.example/#/here/\(thread)",
                        "t3code://app/#/here/--base-dir=x"] {
            #expect(T3Thread.id(in: address, environment: "here") == nil, "\(address)")
        }
        #expect(T3Thread.id(in: nil, environment: "here") == nil && T3Thread.id(in: "t3code://app/#/here/\(thread)", environment: nil) == nil)
    }

    @Test func onlyAReceiptCounts() {
        #expect(T3Thread.receipt(#"{"threadId":"a","delivery":"queued"}"#) == .queued)
        #expect(T3Thread.receipt("warning: old\n{\"delivery\":\"started\"}") == .started)
        #expect(T3Thread.receipt(#"{"threadId":"a","requestId":"q","delivery":"answered"}"#) == .answered)
        for other in ["", "Queued.", "{}", #"{"delivery":"lost"}"#] { #expect(T3Thread.receipt(other) == nil) }
    }

    @Test(arguments: ["Coloca na fila", "Bota isso na fila.", "Manda queued", "Envia como queued", "Enfileira", "Enfileira essa mensagem", "Manda pra fila", "Clica no botão de queue", "Queue it", "Put it in the queue", "Deixa na fila"])
    func knowsTheQueueByName(_ words: String) {
        #expect(T3Composer.asksForQueue(words) && T3Composer.requestsSend(words))
    }

    @Test(arguments: ["Não coloca na fila", "O que tá na fila?", "Tira da fila", "A fila tá grande", "Envia", "Coloca na fila do banco"])
    func otherTalkOfQueuesSendsNothing(_ words: String) { #expect(!T3Composer.asksForQueue(words)) }

    @Test func splitsTheMessageFromTheOrder() {
        for (said, message) in [("Escreve revisa os testes e coloca na fila.", "Revisa os testes"), ("Escreve: roda o build e me diz o erro e envia", "Roda o build e me diz o erro"),
                                ("Coloca na fila: revisa os testes", "Revisa os testes"), ("Enfileira: depois faz o deploy", "Depois faz o deploy"), ("Digita atualiza o README, e manda", "Atualiza o README")] {
            #expect(T3Composer.dictated(said) == message, "\(said)")
        }
        for said in ["Escreve revisa os testes", "Envia", "Coloca na fila", "Não escreve isso e envia", "Escreve isso e não envia", "Escreve pra Ana que eu chego e envia"] {
            #expect(T3Composer.dictated(said) == nil, "\(said)")
        }
    }

    @Test func everyNameOfTheButtonIsKnown() {
        for (label, action) in [("Compact and send", T3Composer.Action.send), ("Compactar e enviar", .send), ("Update queued message", .edit), ("Atualizar mensagem na fila", .edit)] { #expect(T3Composer.Action(label) == action) }
        // Goes on with the agent's work and sends nothing that was written.
        for label in ["Resume thread", "Retomar thread", "Stop generation", "Sending when ready"] { #expect(T3Composer.Action(label) == nil) }
    }
}
