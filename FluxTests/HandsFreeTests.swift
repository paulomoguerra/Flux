import Foundation
import Testing
@testable import Flux

@Suite struct HandsFreeTests {
    private let rate = Int(Recorder.sampleRate)

    /// The voice detector's chances for this many seconds of quiet (0.05) or speech (0.95).
    private func chances(_ seconds: Double, voice: Bool) -> [Float] {
        Array(repeating: voice ? 0.95 : 0.05, count: Int(seconds * Recorder.sampleRate) / Endpointer.chunk)
    }

    /// Feeds the chances in the slices the listening loop reads, about 60 ms each.
    private func run(_ all: [Float], through endpointer: inout Endpointer) -> [Range<Int>] {
        stride(from: 0, to: all.count, by: 2).compactMap { endpointer.feed(Array(all[$0 ..< min(all.count, $0 + 2)])) }
    }

    @Test func aPauseEndsTheRequestAndKeepsItsStart() {
        var endpointer = Endpointer()
        let found = run(chances(1.0, voice: false) + chances(1.2, voice: true) + chances(1.5, voice: false), through: &endpointer)
        #expect(found.count == 1)
        let range = found[0]
        // Starts the pre-roll before the voice, and ends the pause length after it.
        #expect(abs(range.lowerBound - Int((1.0 - Endpointer.preRoll) * Double(rate))) <= Endpointer.chunk * 2)
        #expect(abs(range.upperBound - Int((2.2 + Endpointer.endAfter) * Double(rate))) <= Endpointer.chunk * 2)
    }

    @Test func aShortGapInsideASentenceDoesNotEndIt() {
        var endpointer = Endpointer()
        let all = chances(0.5, voice: false) + chances(0.8, voice: true) + chances(0.4, voice: false) + chances(0.8, voice: true) + chances(1.5, voice: false)
        #expect(run(all, through: &endpointer).count == 1)
    }

    @Test func aBlipIsNotSpeech() {
        var endpointer = Endpointer()
        let all = chances(3, voice: false) + chances(0.06, voice: true) + chances(2, voice: false)
        #expect(run(all, through: &endpointer).isEmpty)
        #expect(!endpointer.inSpeech)
    }

    @Test func endlessSpeechIsCutAtTheLongestRequest() {
        var endpointer = Endpointer()
        let found = run(chances(0.5, voice: false) + chances(Endpointer.longest + 2, voice: true), through: &endpointer)
        #expect(found.first.map { $0.count <= Int((Endpointer.longest + Endpointer.preRoll) * Double(rate)) + Endpointer.chunk } == true)
    }

    @Test(arguments: ["Tchau.", "Tchau, Flux!", "Ok, obrigado, tchau.", "Até mais", "É isso, até logo.", "Encerrar a conversa.", "Bye!", "That's all, thanks.", "Goodbye Flux", "Tchau, filho.", "Chao."])
    func goodbyesEndTheConversation(_ text: String) {
        #expect(HandsFree.isGoodbye(text))
    }

    @Test(arguments: ["Manda tchau pra Ana.", "Limpa o chão.", "Como se diz tchau em francês?", "Abre a calculadora.", "Say bye to the team", ""])
    func sentencesThatMentionAGoodbyeDoNot(_ text: String) {
        #expect(!HandsFree.isGoodbye(text))
    }

    @Test func ambiguousSpeechRequiresASecondReading() {
        #expect(HandsFree.uncertainScroll("Tudo bem, vou lá para cima.") == .scroll(.up, .normal))
        #expect(HandsFree.uncertainScroll("Vou lá pra baixo.") == .scroll(.down, .normal))
        #expect(HandsFree.uncertainScroll("Escreve que vou lá pra cima") == nil)
        #expect(HandsFree.uncertainScroll("Não vou lá para cima") == nil)
        #expect(QuickCommand.parse("vou lá para cima", apps: { _ in nil }) == nil)
    }

    @Test func sayingItsNameIsRecognized() {
        #expect(HandsFree.namesFlux("Flux, que horas são?"))
        #expect(!HandsFree.namesFlux("O fluxo de caixa está ruim."))
    }
}
