import Testing
@testable import Flux

@Suite struct MissingControlTests {
    private let screen = Screen(title: "Documentos", controls: [
        .init(row: 1, role: "Button", label: "Abrir painel de filtros, 3 ativos"), .init(row: 2, role: "Button", label: "Baixar"), .init(row: 3, role: "Button", label: "Baixar"),
        .init(row: 4, role: "Button", label: "Pull requests"),
    ])

    @Test func theClueSaysWhyTheNameDidNotDo() {
        #expect(screen.clue(about: "Baixar").hasPrefix("2 controls are called “Baixar”"))
        #expect(screen.clue(about: "Filtros").contains("“Abrir painel de filtros, 3 ativos”"))
        #expect(screen.clue(about: "Pull Request").contains("“Pull requests”"))
        #expect(screen.clue(about: "Exportar") == "No name comes close to “Exportar”.")
    }

    @Test(arguments: [("cmd+,", ","), ("cmd+-", "-"), ("cmd++", "="), ("cmd+t", "t"), ("cmd-t", "t"), ("ctrl, tab", "tab"), ("return", "return")])
    func aSignCanBeTheKey(keys: String, key: String) { #expect(SafetyGate.parseKeys(keys).key == key) }

    @Test func modifiersAloneAreNotAKey() { #expect(SafetyGate.parseKeys("cmd").key == nil && SafetyGate.parseKeys("cmd+").key == nil) }

    @Test func whatHasOneMeaningNeedsNoBrain() async {
        let apps: (String) -> String? = { $0 == "musica" || $0 == "muse" ? "com.example.\($0)" : nil }
        func decide(_ text: String) async -> TerraDecision? { await NavigationShortcut.plain(text, apps: apps) { screen } }
        #expect(await decide("Abre o Muse.")?.action == .open_app)
        #expect(await decide("Clica em pull requests.") == TerraDecision(action: .click, value: "pull requests", target: ""))
        #expect(await decide("Aumenta o volume")?.action == .set_volume)
        for text in ["Clica em baixar", "Clica em filtros", "Abre o Figma", "Abre o Muse e toca uma música", "Não abre o Muse", "Você pode abrir o Muse?", "Feito, boa", "Mais baixo", "Clica em pull requests com o mouse"] {
            let found = await decide(text)
            #expect(found == nil, "\(text)")
        }
    }

    @Test @MainActor func onlyAPlainScrollIsSkippedWhenStale() {
        for text in ["Rola pra baixo.", "Rola para cima", "Mais um pouco"] { #expect(NavigationShortcut.isScroll(text), "\(text)") }
        for text in ["Clica no feed", "Rola pra baixo e clica em Salvar", "Volta na foto do gato"] { #expect(!NavigationShortcut.isScroll(text), "\(text)") }
    }
}

@Suite struct DraftCorrectionTests {
    @Test func aRemarkAboutTheTextTakesItAlong() {
        for text in ["Não é Muse com M-U-Z-I, é Muse com M-U-S-E.", "Corrija a palavra Mose pela correta.", "É só apagar o errado e escrever o certo", "deixa mais curto", "The word is wrong, fix it"] {
            #expect(ChatContext.mayBeCorrection(text), "\(text)")
        }
        for text in ["Rola pra baixo", "Que horas são?", "Abre o Safari"] { #expect(!ChatContext.mayBeCorrection(text), "\(text)") }
    }

    @Test func aCorrectionNeedsItsText() {
        #expect(throws: TerraDecision.Invalid.self) { try TerraDecision.decode(#"{"action":"edit_draft","value":" ","target":""}"#, alreadyActed: false) }
        #expect((try? TerraDecision.decode(#"{"action":"edit_draft","value":"Oi, Ana","target":""}"#, alreadyActed: false))?.action == .edit_draft)
    }
}
