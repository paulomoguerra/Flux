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
}
