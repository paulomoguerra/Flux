import Foundation
import Testing
@testable import Flux

/// Which requests structured mode answers without the provider. Only the time, the date, plain arithmetic, one installed app to open,
/// and a clear scroll; anything that changes something, or names an app that is not installed, goes to the brain.
@Suite struct AgentSessionShortcutTests {
    private let installed: (String) -> String? = { $0.lowercased().contains("calc") ? "com.apple.calculator" : nil }
    private let none: (String) -> String? = { _ in nil }

    @Test func theTimeDateAndArithmeticAreStrictShortcuts() {
        #expect(AgentShortcut.isStrict("que horas são?", language: .pt, apps: none))
        #expect(AgentShortcut.isStrict("quanto é 2 + 2?", language: .pt, apps: none))
    }

    @Test func anInstalledAppAndAClearScrollAreStrictShortcuts() {
        #expect(AgentShortcut.isStrict("abre a Calculadora", language: .pt, apps: installed))
        #expect(AgentShortcut.isStrict("rola para baixo", language: .pt, apps: none))
    }

    @Test func everythingElseGoesToTheBrain() {
        #expect(!AgentShortcut.isStrict("abre o Safari", language: .pt, apps: none), "an app that is not installed is the brain's")
        #expect(!AgentShortcut.isStrict("fecha a janela", language: .pt, apps: installed), "closing is not a strict shortcut")
        #expect(!AgentShortcut.isStrict("apaga o arquivo do relatório", language: .pt, apps: installed))
        #expect(!AgentShortcut.isStrict("abre a Calculadora e apaga o arquivo", language: .pt, apps: installed), "a second command is not strict")
    }
}
