import Foundation
import Testing
@testable import Flux

@Suite struct TrailTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func turn(_ said: String, _ did: [Trail.Act] = [], told: String = "Pronto.", ago: TimeInterval = 30, app: String? = "Notas", ok: Bool = true) -> Trail.Turn {
        .init(at: now.addingTimeInterval(-ago), said: said, app: app, window: "Compras", did: did, told: told, ok: ok)
    }

    @Test func aBrainIsToldWhatWasDoneAndWhatStoppedIt() {
        var trail = Trail()
        trail.add(turn("clica em Baixar", [.init(text: "press \"Baixar\"", ok: true, why: nil)], ago: 60))
        trail.add(turn("fecha a janela", [.init(text: "press_keys cmd+w", ok: false, why: "Nothing changed.")], told: "Não consegui ver se fechou.", ago: 20, ok: false))
        let text = trail.text(now: now)
        #expect(text.contains("They said: “clica em Baixar”. You did: press \"Baixar\"") && text.contains("press_keys cmd+w — FAILED: Nothing changed."))
        #expect(text.range(of: "Baixar")!.lowerBound < text.range(of: "cmd+w")!.lowerBound && text.contains("in Notas (“Compras”)"))
    }

    @Test func itIsShortAndForgets() {
        var trail = Trail()
        for number in 0..<40 { trail.add(turn("pedido \(number) " + String(repeating: "a", count: 900), ago: Double(40 - number))) }
        #expect(trail.turns.count == Trail.most && trail.text(now: now).count <= Trail.budget + 20 && trail.text(now: now).contains("pedido 39"))
        #expect(trail.text(now: now.addingTimeInterval(Trail.lifetime + 60)).isEmpty)
    }

    @Test func secretsDoNotStay() {
        var trail = Trail()
        trail.add(turn("a senha é girassol42", told: "Anotei."))
        #expect(!trail.text(now: now).contains("girassol42"))
    }

    @Test(arguments: [("não, era o contrato da loja", true), ("faz a mesma coisa com a planilha", true), ("eu pedi pra fechar", true), ("de novo", true),
                      ("não, não compartilha", false), ("não compartilha", false), ("não envia", false), ("qual é a previsão do tempo?", false), ("abre o Safari e o Mail", false), ("não era o relatório, era o contrato", true), ("abre o Safari", false), ("não", false)])
    func aCorrectionCarriesTheOrderBehindIt(said: String, carries: Bool) {
        var trail = Trail()
        trail.add(turn("compartilha o relatório de vendas", [.init(text: "press \"Compartilhar\"", ok: true, why: nil)]))
        trail.add(turn("que horas são?", told: "São 10h.", ago: 10))
        #expect((trail.order(behind: said, now: now) == "compartilha o relatório de vendas") == carries)
        #expect(trail.order(behind: said, now: now.addingTimeInterval(600)) == nil)
    }

    @Test func aRefusalInBetweenTakesTheOrderBack() {
        var trail = Trail()
        trail.add(turn("envia pro João", [.init(text: "press", ok: true, why: nil)], ago: 60))
        trail.add(turn("não envia mais nada", ago: 20))
        #expect(trail.order(behind: "de novo", now: now) == nil)
    }

    @Test func confidentialPagesAreKnownByTheirTitle() {
        for (app, title) in [("Safari", "Itaú – Extrato"), ("Google Chrome", "Caixa de entrada (3) - Gmail"), ("1Password", "Cofre"), ("Mail", ""), ("WhatsApp", "")] { #expect(SafetyGate.isPrivate(app: app, title: title), "\(app) \(title)") }
        for (app, title) in [("Safari", "Receita de pão"), ("Finder", "Downloads"), ("Notas", "Compras")] { #expect(!SafetyGate.isPrivate(app: app, title: title), "\(app) \(title)") }
    }

    @Test func whatWasWrittenIsNotInAStep() {
        #expect(Toolbox.summary("note_add", ["title": .string("Segredo"), "text": .string("abc")]) == "note_add")
        #expect(Toolbox.summary("mouse", ["action": .string("click"), "what": .string("X")]) == "mouse “click” “X”")
    }

    @Test func whatABrainReadsInTheThreadIsSavedOnlyWhenAsked() {
        #expect(Mind.memoryCommand(chosen: "forget: last", said: "apaga isso que você guardou") == .forgetLast)
        #expect(Mind.memoryCommand(chosen: "remember: gosta de café", said: "anota isso aí") == .remember("gosta de café"))
        #expect(Mind.memoryCommand(chosen: "remember: gosta de café", said: "que café bom") == nil && Mind.memoryCommand(chosen: "forget: café", said: "quero um café") == nil)
        #expect(Mind.memoryCommand(chosen: "remember: precisa de pilha", said: "guarda que preciso de pilha, não, não guarda nada") == nil)
        #expect(Mind.memoryCommand(in: "guarda que preciso de pilha, não, não guarda nada não") == nil && Mind.memoryCommand(in: "guarda que eu não gosto de coentro") == .remember("eu não gosto de coentro"))
    }

    /// Flux once said it had no way to keep watch, because nobody had told it.
    @Test @MainActor func everyToolIsInTheListOfWhatItHas() {
        let told = TerraDecision.instructions(pt: true)
        for tool in (Toolbox.specs + Toolbox.reach + Toolbox.direct).map(\.name) where tool != "say" { #expect(told.contains(tool), "\(tool)") }
    }
}
