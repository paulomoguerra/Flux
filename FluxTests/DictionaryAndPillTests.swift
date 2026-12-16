import Foundation
import Testing
@testable import Flux

@Suite struct VoiceDictionaryTests {
    @Test func phrasesAreLiteralWholeWordsAndAppliedOnce() throws {
        var words = VoiceDictionary()
        try words.save(spelling: "João")
        try words.save(spelling: "Skybook", heardAs: "sky book")
        try words.save(spelling: "C++", heardAs: "cê mais mais")
        try words.save(spelling: "Flux Studio", heardAs: "João Silva")
        #expect(words.applying(to: "Escreve pra JOAO que uso sky book, SkyBook e cê mais mais.") == "Escreve pra João que uso Skybook, Skybook e C++.")
        #expect(words.applying(to: "joaozinho, SuperSkyBook, JOAO_2") == "joaozinho, SuperSkyBook, JOAO_2")
        #expect(words.applying(to: "👋🏽 João Silva e Joao") == "👋🏽 Flux Studio e João")
        #expect(words.applying(to: "João Silva") == "Flux Studio")
        #expect(words.applying(to: "C++!") == "C++!")
    }

    @Test func conflictingNamesDoNotOverrideAnotherEntry() throws {
        var words = VoiceDictionary()
        try words.save(spelling: "  Lucas   Vidal ", heardAs: "Lucas Vidall")
        let entry = try #require(words.entries.first)
        #expect(entry.spelling == "Lucas Vidal")
        #expect(throws: VoiceDictionary.Problem.self) { try words.save(spelling: "lucas vidall") }
        #expect(throws: VoiceDictionary.Problem.self) { try words.save(spelling: "Novo", heardAs: "lucas vidal") }
        #expect(throws: VoiceDictionary.Problem.self) { try words.save(spelling: "  ") }
        #expect(throws: VoiceDictionary.Problem.self) { try words.save(spelling: "A\nB") }
        try words.save(spelling: "Lucas Vidal", heardAs: "Lucas Vídal", editing: entry.id)
        #expect(words.entries.count == 1 && words.entries[0].heardAs.isEmpty)
        words.remove(entry.id)
        #expect(words.entries.isEmpty)
    }

    @Test func personalWordsHavePriorityOverAppNames() throws {
        var words = VoiceDictionary()
        try words.save(spelling: "Brave", heardAs: "Breive")
        let hints = words.hints(adding: ["BRAVE"] + (0..<110).map { "App \($0)" })
        #expect(hints.count == 100 && hints[0] == "Brave" && hints[1] == "App 0")
        #expect(!hints.contains("Breive"))
        #expect(QuickCommand.read(words.applying(to: "Abre o Breive")) { $0 == "brave" ? "com.brave.Browser" : nil }.commands == [.openApp(name: "brave", bundleID: "com.brave.Browser")])
        #expect(QuickCommand.read(words.applying(to: "Não abre o Breive")) { $0 == "brave" ? "com.brave.Browser" : nil }.commands.isEmpty)
    }

    @Test @MainActor func settingsPersistAndStayWithinProfile() throws {
        let suite = "test.flux.pill.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AppSettings(defaults: defaults)
        try first.dictionary.save(spelling: "Skybook", heardAs: "sky book")
        first.pillPosition = PillPosition(frame: CGRect(x: 10, y: 60, width: 304, height: 42),
                                           visible: CGRect(x: 0, y: 0, width: 1400, height: 900), display: 7)
        let next = AppSettings(defaults: defaults)
        #expect(next.dictionary == first.dictionary)
        #expect(next.pillPosition == first.pillPosition)
        next.pillPosition = nil
        next.dictionary.remove(try #require(next.dictionary.entries.first?.id))
        let empty = AppSettings(defaults: defaults)
        #expect(empty.pillPosition == nil && empty.dictionary.entries.isEmpty)
    }
}

@Suite struct PillTests {
    @Test func positionTracksTheDisplayWhenContentGrows() {
        let visible = CGRect(x: -1600, y: -260, width: 1600, height: 980)
        let frame = CGRect(x: -304, y: -260, width: 304, height: 42)
        let saved = PillPosition(frame: frame, visible: visible, display: 2)
        #expect(saved.frame(size: frame.size, visible: visible) == frame)
        let expanded = saved.frame(size: CGSize(width: 356, height: 220), visible: visible)
        #expect(expanded.maxX == visible.maxX && expanded.minY == frame.minY)
        let middle = CGRect(x: -980, y: 100, width: 304, height: 42)
        let anchored = PillPosition(frame: middle, visible: visible, display: 2)
        let typing = anchored.frame(size: CGSize(width: 356, height: 84), visible: visible)
        #expect(typing.minX == middle.minX && typing.maxY == middle.maxY)
        let other = CGRect(x: 0, y: 20, width: 1120, height: 710)
        #expect(other.contains(saved.frame(size: expanded.size, visible: other)))
        #expect(PillPosition.initial(size: frame.size, visible: other, session: true).maxY == other.maxY - 10)
    }

    @Test func offscreenDropsAreClamped() {
        let visible = CGRect(x: 20, y: 30, width: 1200, height: 700)
        let outside = CGRect(x: 1500, y: -800, width: 304, height: 42)
        let point = PillPosition(frame: outside, visible: visible, display: 3)
        #expect(visible.contains(point.frame(size: outside.size, visible: visible)))
    }

    @Test func captionPriorities() {
        let last = TranscriptEntry(kind: .flux, text: "Dá 36.")
        func render(_ phase: Phase, _ hearing: String = "", _ stream: String = "", _ result: TranscriptEntry? = nil) -> PillText {
            .display(phase: phase, hearing: hearing, request: "Quanto?", stream: stream, feedback: result, muted: false, session: true, pt: true)
        }
        #expect(render(.listening, "Rola para", "", last).body == "Rola para")
        #expect(render(.acting("scroll down")).body == "Rolando para baixo")
        #expect(render(.thinking).body == "Quanto?")
        #expect(render(.thinking, "", "Trinta").body == "Trinta")
        #expect(render(.listening, "", "", last).body == "Dá 36.")
        #expect(render(.idle, "", "", .init(kind: .alert, text: "Falhou")).isError)
        #expect(render(.confirming("Confirma?"), "Outra frase", "", last).body.isEmpty)
    }
}
