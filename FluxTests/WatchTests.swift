import Foundation
import Testing
@testable import Flux

@MainActor
struct WatchTests {
    private func read(_ text: String) -> WatchRequest? { WatchRequest.read(text) }

    @Test func readsWhatToWaitForAndWhatToDoThen() {
        #expect(read("me avisa quando terminar") == .init(condition: .finished, isBare: true))
        #expect(read("Flux, me avisa quando o build terminar.") == .init(condition: .finished))
        #expect(read("quando o download acabar, me avisa") == .init(condition: .finished))
        #expect(read("avisa quando aparecer Aprovado") == .init(condition: .appears("Aprovado")))
        #expect(read("me avisa quando a Ana responder") == .init(condition: .answered))
        #expect(read("me avisa se mudar") == nil)
        #expect(read("me avisa quando a página mudar") == .init(condition: .changed))
        #expect(read("Quando terminar, clica em Publicar") == .init(condition: .finished, followUp: "clica em Publicar", isBare: true))
        #expect(read("me avisa quando aparecer Pronto e clica em Enviar") == .init(condition: .appears("Pronto"), followUp: "clica em Enviar"))
        #expect(read("espera carregar e depois clica em Entrar") == .init(condition: .finished, followUp: "clica em Entrar", isBare: true))
        #expect(read("let me know when the build finishes") == .init(condition: .finished))
        #expect(read("when it says Ready, click Deploy") == .init(condition: .appears("Ready"), followUp: "click Deploy"))
    }

    @Test func leavesTalkAndOtherOrdersAlone() {
        for text in ["quando terminar a reunião eu volto", "me fala quando termina o prazo", "me diz quando foi a última Copa",
                     "não me avisa quando terminar", "quando eu acabar, me avisa", "manda pra Ana: me avisa quando chegar",
                     "abre o Safari", "espera", "quando foi isso?"] {
            #expect(WatchRequest.order(in: text) == nil, "\(text)")
        }
        #expect(WatchRequest.order(in: "para de vigiar") == .stop)
        #expect(WatchRequest.order(in: "cancela o aviso") == .stop)
        #expect(WatchRequest.order(in: "não precisa mais avisar") == .stop)
        #expect(WatchRequest.order(in: "o que você está vigiando?") == .list)
    }

    @Test func finishedNeedsSomethingToHaveBeenUnderWay() {
        let start = Date()
        var still = WatchJudge(.finished, first: .init(lines: ["a"]))
        for second in 1...60 { #expect(still.feed(.init(lines: ["a"]), at: start + Double(second)) == nil) }

        var build = WatchJudge(.finished, first: .init(lines: ["step 1"]))
        #expect(build.feed(.init(lines: ["step 2"]), at: start + 2) == nil)
        #expect(build.feed(.init(lines: ["step 2"]), at: start + 10) == nil)
        #expect(build.feed(.init(lines: ["step 3"]), at: start + 12) == nil)
        #expect(build.feed(.init(lines: ["step 3"]), at: start + 23) == nil)
        #expect(build.feed(.init(lines: ["step 3"]), at: start + 24) == .wentQuiet(12))

        var writing = WatchJudge(.finished, first: .init(lines: ["x"], isBusy: true))
        #expect(writing.feed(.init(lines: ["x y"]), at: start + 2) == nil)
        #expect(writing.feed(.init(lines: ["x y"], isBusy: true), at: start + 4) == nil)
        #expect(writing.feed(.init(lines: ["x y z"]), at: start + 6) == nil)
        #expect(writing.feed(.init(lines: ["x y z"]), at: start + 8) == nil)
        #expect(writing.feed(.init(lines: ["x y z"]), at: start + 10) == .noLongerBusy)
    }

    @Test func aWordCountsOnlyWhenItIsNew() {
        #expect(WatchJudge(.appears("aprovado"), first: .init(lines: ["Pedido APROVADO"])).alreadyThere)
        var judge = WatchJudge(.appears("Aprovado"), first: .init(lines: ["Pendente"]))
        #expect(judge.feed(.init(lines: ["Pendente", "Outro"]), at: Date()) == nil)
        #expect(judge.feed(.init(lines: ["Pedido aprovado"]), at: Date()) == .line("Aprovado"))
    }

    @Test func myOwnWordsAreNotAnAnswer() {
        var judge = WatchJudge(.answered, first: .init(lines: ["Oi"]))
        for _ in 0..<3 {
            #expect(judge.feed(.init(lines: ["Oi", "Ana está digitando…", "Sua mensagem, tudo bem?"], fields: ["rascunho"]), at: Date()) == nil)
        }
        #expect(judge.feed(.init(lines: ["Oi", "Tudo ótimo"]), at: Date()) == nil)
        #expect(judge.feed(.init(lines: ["Oi", "Tudo ótimo"]), at: Date()) == .line("Tudo ótimo"))
    }
}

@MainActor
struct WatchedFieldTests {
    @Test func whatTheUserTypesIsNotSomethingThatAppeared() {
        let field: [[String: Any]] = [["role": "AXTextField", "value": "Aprovado"], ["role": "AXTextArea", "value": "Aprovado"]]
        #expect(WindowText(elements: field, terminal: false).count(of: "Aprovado") == 0)
        #expect(WindowText(elements: field, terminal: true).count(of: "Aprovado") == 1)
        #expect(WindowText(elements: [["role": "AXStaticText", "value": "Aprovado"]], terminal: false).count(of: "Aprovado") == 1)
    }
}
