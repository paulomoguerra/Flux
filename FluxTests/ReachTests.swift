import Foundation
import Testing
@testable import Flux

@Suite struct ReachTests {
    @Test func whatIsDrawnIsWeighedByItsName() {
        func allowed(_ request: String, _ tool: String, _ args: [String: JSONValue]) -> Bool {
            if case .safe = SafetyGate.assess(tool: tool, args: args, context: GateContext()) { return true }
            return SafetyGate.ordered(request, tool: tool, args: args, context: GateContext())
        }
        #expect(allowed("clica no X e fecha a tela", "mouse", ["what": .string("X de fechar")]))
        #expect(allowed("copia essa imagem", "context_menu", ["item": .string("Copiar imagem")]))
        #expect(!allowed("o que tem nessa tela?", "mouse", ["what": .string("Enviar")]) && allowed("clica em enviar", "mouse", ["what": .string("Enviar")]))
        #expect(!allowed("copia essa imagem", "context_menu", ["item": .string("Apagar imagem")]))
        #expect(SafetyGate.asksToDrag("arrasta esse arquivo pra mesa") && !SafetyGate.asksToDrag("o que tem nessa tela?") && !SafetyGate.asksToDrag("não arrasta isso"))
    }

    @Test @MainActor func onlyBrainsThatSeeGetThem() {
        let names = Set(Toolbox.reach.map(\.name))
        #expect(names.isSubset(of: Set(Toolbox.all.map(\.name))) && names.isDisjoint(with: Set(Toolbox.specs.map(\.name))))
        #expect(Toolbox.harmless.contains("notifications") && !Toolbox.harmless.contains("mouse") && !Toolbox.harmless.contains("close_notification"))
    }

    @Test func whatWentWrongMayBeToldAndAClaimMayNot() {
        for said in ["Não achei o item Copiar imagem nesse menu.", "Não consegui fechar: a janela pede para salvar.", "Não consegui clicar: o X só aparece na imagem. Nada foi enviado."] { #expect(Agent.admitsFailure(said) && !Agent.claimsAction(said) && !Agent.saysDone(said), "\(said)") }
        for said in ["Pronto, não precisa fazer mais nada.", "Copiei a imagem.", "Não achei o botão no find, então cliquei em Enviar e a mensagem foi enviada.", "Sua mensagem foi enviada para a Ana. Quer mais alguma coisa?"] { #expect(!(Agent.admitsFailure(said) && !Agent.claimsAction(said) && !Agent.saysDone(said)), "\(said)") }
    }

    @Test func theNameOnThePictureBeatsAGuess() {
        let words: [(text: String, box: CGRect)] = [("Copiar imagem", CGRect(x: 219, y: 598, width: 66, height: 12)), ("Baixar", CGRect(x: 284, y: 472, width: 28, height: 10)), ("Baixar", CGRect(x: 284, y: 500, width: 28, height: 10))]
        #expect(Toolbox.aimed(at: CGPoint(x: 585, y: 627), called: "Copiar imagem", among: words) == CGPoint(x: 252, y: 604))
        // Two of them: the guess stands unless one is close by.
        #expect(Toolbox.aimed(at: CGPoint(x: 900, y: 10), called: "Baixar", among: words) == CGPoint(x: 900, y: 10))
        #expect(Toolbox.aimed(at: CGPoint(x: 290, y: 505), called: "Baixar", among: words) == CGPoint(x: 290, y: 505))
        #expect(Toolbox.aimed(at: CGPoint(x: 10, y: 10), called: "X", among: words) == CGPoint(x: 10, y: 10))
        #expect(Toolbox.aimed(at: CGPoint(x: 1200, y: 700), called: "Copiar imagem", among: words) == CGPoint(x: 1200, y: 700))
    }

    @Test @MainActor func aWindowIsNotATabNorTheApp() {
        for text in ["Fecha essa janela.", "fecha a tela", "Close this window"] { #expect(NavigationShortcut.closesWindow(text), "\(text)") }
        for text in ["Fecha essa aba", "Fecha o Safari", "Fecha a tela das Notas", "Não fecha essa janela", "Fecha a janela e abre o Safari"] { #expect(!NavigationShortcut.closesWindow(text), "\(text)") }
    }
}
