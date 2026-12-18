import Foundation
import Testing
@testable import Flux

@Suite struct SecondEarTests {
    @Test func plainOrdersAreNotHeardTwice() {
        for text in ["para", "Para!", "sim", "não", "tchau", "rola pra baixo", "mais um pouco", ""] { #expect(!SecondEar.isNeeded(after: text), "\(text)") }
        for text in ["Clica em sete Gis.", "Faz o comê e depois o Pache.", "Escreve que eu chego em dez minutos", "rola pra baixo e clica em saveng", "O que você acha desse layout?", "Escreve feedback do Layal no título.", "Testa o check-de no mobile."] {
            #expect(SecondEar.isNeeded(after: text), "\(text)")
        }
    }

    @Test func whispersWordsAreTheBetterOnes() {
        #expect(SecondEar.choose("Abre o pulo recueste do projeto.", "Abre o Pool Request do projeto.")
                == .init(text: "Abre o Pool Request do projeto.", other: "Abre o pulo recueste do projeto."))
        #expect(SecondEar.choose("Clica em salvar", "Clica em Salvar.") == .init(text: "Clica em salvar"))
        #expect(SecondEar.choose("Clica em salvar", nil) == .init(text: "Clica em salvar"))
        #expect(SecondEar.choose("Clica em salvar", "  ") == .init(text: "Clica em salvar"))
        #expect(SecondEar.choose("Clica em salvar", "Κλικ") == .init(text: "Clica em salvar"))
    }

    /// Whisper sometimes goes on writing in silence, or stops halfway.
    @Test func wordsMadeUpOrLostDoNotWin() {
        #expect(SecondEar.choose("Clica em salvar", "Obrigado por assistir, não esqueça de deixar o seu like e se inscrever no canal.").text == "Clica em salvar")
        #expect(SecondEar.choose("Manda um feedback sobre o layout novo para o time", "Manda").text == "Manda um feedback sobre o layout novo para o time")
    }

    @Test func englishWordsDoNotChangeTheLanguageOfTheAnswer() {
        for text in ["Faz o deploy da landing page", "Clica em sign in e depois em continue", "O build quebrou, olha o log do erro", "Testa o checkout no mobile", "Que horas são?", "Roda o script de novo"] {
            #expect(Speechify.mixedLanguage(of: text, fallback: .en) == .pt, "\(text)")
        }
        for text in ["Open the settings and turn on dark mode", "What do I have tomorrow?", "Click on save and close the window", "Remind me to call the dentist at nine"] {
            #expect(Speechify.mixedLanguage(of: text, fallback: .pt) == .en, "\(text)")
        }
    }

    @Test @MainActor func onlyMixingTheTwoLoadsWhisper() throws {
        let name = "SecondEarTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.select(.codex)
        settings.recognizer = .apple
        settings.spokenLanguage = .portuguese
        #expect(!settings.hearsTwice && !settings.hasModelsToLoad && settings.spokenLanguage.isPortuguese)
        settings.spokenLanguage = .both
        #expect(settings.hearsTwice && settings.hasModelsToLoad && settings.hearsLive && settings.loadedRecognizer == SecondEar.repo)
        settings.recognizer = .parakeet
        #expect(!settings.hearsTwice && settings.loadedRecognizer == SpeechRecognizer.parakeet.rawValue)
        #expect(!SpokenLanguage.english.isPortuguese)
    }

    /// The language picked in Settings is the one the app opens with next time, and the one the recognizer is told.
    @Test @MainActor func theChosenLanguageSurvivesARestart() throws {
        let name = "SecondEarTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for language in SpokenLanguage.allCases {
            AppSettings(defaults: defaults).spokenLanguage = language
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.spokenLanguage == language && reopened.spokenLanguage.code == language.code)
        }
    }
}
