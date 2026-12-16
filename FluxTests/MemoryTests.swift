import Foundation
import Testing
@testable import Flux

@Suite struct MemoryStoreTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("flux-tests-\(UUID().uuidString)").appendingPathComponent("Me.md")
    }

    @Test func factsSurviveAReload() {
        let file = temporaryFile()
        var store = MemoryStore(file: file)
        let first = store.add("O usuário tem um cachorro chamado Thor.")
        let second = store.add("The user works on iPhone apps.")
        #expect(first == .added && second == .added)
        let reloaded = MemoryStore(file: file)
        #expect(reloaded.facts.map(\.text) == ["O usuário tem um cachorro chamado Thor.", "The user works on iPhone apps."])
        #expect(reloaded.facts.allSatisfy { $0.date.count == 10 })
    }

    @Test func nearDuplicatesAndJunkAreNotStored() {
        var store = MemoryStore(file: temporaryFile())
        let results = [
            store.add("O usuário tem um cachorro chamado Thor."),
            store.add("o usuário tem um cachorro chamado thor"),
            store.add("ok"),
            store.add("What is the weather today?"),
            store.add(String(repeating: "long ", count: 60)),
        ]
        #expect(results == [.added, .duplicate, .rejected, .rejected, .rejected])
        #expect(store.facts.count == 1)
    }

    @Test func handEditedFilesAreRead() {
        let parsed = MemoryStore.parse("""
        # About me

        Some intro text that is not a fact.

        - My manager is Meera. <!-- 2026-12-01 -->
        - I like short answers.
        -
        """)
        #expect(parsed == [Fact(text: "My manager is Meera.", date: "2026-12-01"), Fact(text: "I like short answers.", date: "")])
    }

    @Test func forgettingRemovesOnlyWhatMatches() {
        var store = MemoryStore(file: temporaryFile())
        store.add("O usuário tem um chefe chamado Carlos.")
        store.add("O usuário tem um cachorro chamado Thor.")
        let boss = store.forget(about: "chefe")
        #expect(boss.map(\.text) == ["O usuário tem um chefe chamado Carlos."])
        #expect(store.facts.map(\.text) == ["O usuário tem um cachorro chamado Thor."])
        let cat = store.forget(about: "gato")
        #expect(cat.isEmpty)
        let dog = store.forget(about: "meu cachorro Rex")
        #expect(dog.count == 1)
        #expect(store.facts.isEmpty)
        #expect(MemoryStore(file: store.file).facts.isEmpty)
    }

    @Test func recallPrefersTheNewestAndWhatIsAskedAbout() {
        var store = MemoryStore(file: temporaryFile())
        store.add("The user's dentist is Dr. Lima.")
        for topic in ["coffee without sugar", "running at dawn", "jazz records", "mechanical keyboards", "dark chocolate", "old maps",
                      "strategy board games", "mountain hiking", "black and white films", "sourdough baking", "chess openings", "night trains"] {
            store.add("The user likes \(topic).")
        }
        let recalled = store.relevant(to: "When is my dentist appointment?", recent: 4, matches: 3).map(\.text)
        #expect(recalled.first == "The user's dentist is Dr. Lima.")
        #expect(recalled.count == 5)
    }

    @Test(arguments: [
        ("Lembra que o nome do meu cachorro é Thor", Mind.MemoryCommand.remember("o nome do meu cachorro é Thor")),
        ("Remember that I park on level 3.", .remember("I park on level 3")),
        ("Esquece o meu chefe", .forget("chefe")),
        ("Forget about my dentist", .forget("dentist")),
        ("Pode esquecer o Carlos", .forget("carlos")),
        ("Esquece tudo", .forgetEverything),
        ("Flux, esquece o que você sabe sobre a Ana.", .forget("ana")),
        ("Ei Flux, esquece a Ana.", .forget("ana")),
    ])
    func memoryCommandsAreRecognised(text: String, expected: Mind.MemoryCommand) {
        #expect(Mind.memoryCommand(in: text) == expected)
    }

    @Test(arguments: ["Lembra do nome do meu cachorro?", "Você lembra que dia é hoje?", "Abre a calculadora", "Não esquece de fechar a janela",
                      "I always forget my keys", "Esquece", "What did I ask you to remember?"])
    func otherSentencesAreNot(text: String) {
        #expect(Mind.memoryCommand(in: text) == nil)
    }
}

@Suite struct SkillBookTests {
    @Test func recipesRoundTripThroughMarkdown() {
        var skill = AppSkill(app: "Calculadora", notes: ["Use the keyboard for digits."])
        skill.record(request: "limpar tudo e apertar sete", steps: ["find \"Limpar\"", "press \"Limpar Tudo\"", "press \"7\""])
        let parsed = AppSkill.parse(skill.markdown, app: "ignored")
        #expect(parsed.app == "Calculadora")
        #expect(parsed.notes == ["Use the keyboard for digits."])
        #expect(parsed.recipes.count == 1)
        #expect(parsed.recipes[0].steps == ["find \"Limpar\"", "press \"Limpar Tudo\"", "press \"7\""])
        #expect(parsed.recipes[0].uses == 1)
    }

    @Test func aSimilarRequestUpdatesInsteadOfDuplicating() {
        var skill = AppSkill(app: "Notas")
        skill.record(request: "cria uma nota nova", steps: ["press_keys cmd+n"])
        skill.record(request: "Cria uma nova nota", steps: ["menu Arquivo > Nova Nota"])
        #expect(skill.recipes.count == 1)
        #expect(skill.recipes[0].uses == 2)
        #expect(skill.recipes[0].steps == ["menu Arquivo > Nova Nota"])
    }

    @Test func aFailedNewRecipeIsDroppedAndAProvenOneGetsAStrike() {
        var skill = AppSkill(app: "Notas")
        skill.record(request: "cria uma nota nova", steps: ["press_keys cmd+n"])
        let droppedNew = skill.demote(request: "cria uma nota nova")
        #expect(droppedNew)
        #expect(skill.recipes.isEmpty)

        skill.record(request: "apaga a nota", steps: ["press_keys cmd+delete"])
        skill.record(request: "apaga a nota", steps: ["press_keys cmd+delete"])
        let droppedOnFirstStrike = skill.demote(request: "apaga a nota")
        #expect(!droppedOnFirstStrike)
        #expect(skill.recipes[0].failures == 1)
        let droppedOnSecondStrike = skill.demote(request: "apaga a nota")
        #expect(droppedOnSecondStrike)
        #expect(skill.recipes.isEmpty)
    }

    @Test func hintsShowNotesAndOnlyRelatedRecipes() {
        var skill = AppSkill(app: "Calculadora", notes: ["Digits can be typed."])
        skill.record(request: "limpar tudo", steps: ["find \"Limpar\"", "press \"Limpar Tudo\""])
        let related = skill.hints(for: "limpa tudo na calculadora") ?? ""
        #expect(related.contains("Digits can be typed."))
        #expect(related.contains("press \"Limpar Tudo\""))
        let unrelated = skill.hints(for: "qual a raiz quadrada de nove") ?? ""
        #expect(!unrelated.contains("Limpar Tudo"))
        #expect(AppSkill(app: "Empty").hints(for: "anything") == nil)
    }

    @Test func toolFailuresAreRecognisedByTheirWording() {
        for text in ["Could not press it: refused.", "Give the app name.", "There is no window to read. Open an app first.",
                     "That row is not in the last find result. Call find first.", "Nothing in Safari matches \"x\". Try another word, or look.",
                     "Spotify is not running.", "Blocked: Only http and https addresses can be opened."] {
            #expect(Toolbox.isFailure(text))
        }
        for text in ["Pressed \"Salvar\".", "Opened Safari. Its window is \"Apple\".", "Typed the text.", "The volume is now 50 out of 100."] {
            #expect(!Toolbox.isFailure(text))
        }
    }
}

@Suite struct ActivityLogTests {
    @Test func timeAddsUpPerAppAndOldDaysFallOff() {
        var log = ActivityLog(file: FileManager.default.temporaryDirectory.appendingPathComponent("flux-activity-\(UUID().uuidString).json"))
        let today = Date()
        log.credit(app: "Xcode", seconds: 4000, on: today)
        log.credit(app: "Xcode", seconds: 3200, on: today)
        log.credit(app: "Safari", seconds: 600, on: today)
        log.credit(app: "Finder", seconds: 20, on: today)
        #expect(log.top(on: today).first?.app == "Xcode")
        #expect(log.summary(on: today) == "Apps used most today: Xcode (2 h), Safari (10 min).")
        for offset in 1...20 {
            log.credit(app: "Old", seconds: 60, on: today.addingTimeInterval(Double(-offset) * 86_400))
        }
        #expect(log.days.count == ActivityLog.keptDays)
        #expect(log.days[ActivityLog.key(for: today)] != nil)
    }

    @Test func durationsReadNaturally() {
        #expect(ActivityLog.duration(30) == "under a minute")
        #expect(ActivityLog.duration(600) == "10 min")
        #expect(ActivityLog.duration(3600) == "1 h")
        #expect(ActivityLog.duration(5400) == "1 h 30 min")
    }
}
