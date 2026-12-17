import Testing
@testable import Flux

@MainActor
struct RemarkTests {
    @Test func reactionsAskForNothing() {
        for text in ["boa", "Boa!", "isso aí", "hahaha", "kkkkk", "boa, ficou legal", "valeu", "valeu, Flux", "nossa, que legal", "ok, perfeito", "nice, thanks"] {
            #expect(Remark.isOne(text), "not a reaction: \(text)")
        }
        for text in ["boa, agora fecha", "ok?", "isso está errado", "legal, mas troca a cor", "certo vírgula não", "não", "boa noite", "para", "salva", "que horas são"] {
            #expect(!Remark.isOne(text), "\(text)")
        }
    }

    @Test func listeningIsADecisionThatDoesNothing() throws {
        let decision = try TerraDecision.decode(#"{"action":"listen","value":"","target":""}"#, alreadyActed: true)
        #expect(decision.action == .listen)
    }
}
