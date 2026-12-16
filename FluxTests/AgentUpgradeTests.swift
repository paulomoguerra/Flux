import Testing
import Foundation
@testable import Flux

@Suite struct AgentUpgradeTests {
    @Test func groupRepliesKeepNegationAndWritingDoesNotAuthorizeSending() {
        #expect(Dictated.read("Nesse grupo responda, não queria ir, mas vou mesmo assim.") ==
                Dictated(to: nil, text: "Não queria ir, mas vou mesmo assim.", sends: true))
        #expect(Dictated.read("Responde ao João Lima dizendo que não vou, mas desejo sorte.") ==
                Dictated(to: "João Lima", text: "Não vou, mas desejo sorte.", sends: true))
        #expect(Dictated.read("Escreve uma mensagem de resposta pro João Lima dizendo não quero ir mas vou.") ==
                Dictated(to: "João Lima", text: "Não quero ir mas vou.", sends: false))
        #expect(Dictated.read("Não responde ao João dizendo que já saí") == nil)
        #expect(!Dictated.inCurrentChat("Escreve pra ela que aqui é ótimo"))
        #expect(Dictated.sameBody("Eu não vou.", "eu não vou"))
        #expect(!Dictated.sameBody("Eu não vou.", "Eu vou."))
        #expect(!Dictated.sameBody("R$ 1,25", "R$ 125"))
    }

    @Test @MainActor func neverSendAStaleOrReplacedDraft() {
        let window = Toolbox.Target(pid: 42, windowID: 9, appName: "Gym", bundleID: "demo")
        let at = Date()
        let draft = SystemTurn.PendingReply(window: window, chat: "Clube", text: "Vou.", person: "Bia", at: at)
        #expect(draft.matches(window: window, chat: "Clube", draft: "Vou.", now: at))
        #expect(!draft.matches(window: window, chat: "Clube 2", draft: "Vou.", now: at))
        #expect(!draft.matches(window: window, chat: "Clube", draft: "Vou?", now: at))
        #expect(!draft.matches(window: window, chat: "Clube", draft: "Vou.", now: at.addingTimeInterval(181)))
        #expect(!draft.matches(window: nil, chat: "Clube", draft: "Vou.", now: at))
    }

    @Test @MainActor func failedMessageSurvivesInterveningSpeechAndRestart() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let memory = TaskMemory(file: file, enabled: true)
        let now = Date()
        memory.record("Escreve para Bia que chego amanhã", result: "Duas conversas com esse nome.", completed: false, steps: [], persist: true, now: now)
        for noise in ["A.", "Por que você não conseguiu taipe?", "Minha senha é um segredo"] {
            memory.record(noise, result: "?", completed: false, steps: [], persist: true, now: now)
        }
        let restored = TaskMemory(file: file, enabled: true)
        #expect(restored.records.count == 1)
        let answer = try #require(restored.recall("Por que você não conseguiu escrever?", pt: true))
        #expect(restored.recall("Por que você não o conseguiu escrever?", pt: true) == answer)
        #expect(answer.contains("chego amanhã") && answer.contains("Duas conversas"))
        #expect(restored.recall("Qual a previsão do tempo?", pt: true) == nil)
        #expect(restored.recall("Por que eu não durmo?", pt: true) == nil)
        #expect(restored.recall("Onde paramos?", pt: true, now: now.addingTimeInterval(43_201)) == nil)
        restored.clear()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test @MainActor func noJournalStaysInMemoryAndHistoryIsBounded() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let memory = TaskMemory(file: file, enabled: true)
        for n in 1...30 { memory.record("Pedido \(n)", result: "Pronto", completed: true, steps: [], persist: false) }
        #expect(memory.records.count == 20)
        #expect(memory.records.first?.request == "Pedido 11")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(memory.context().contains("Pedido 30") && !memory.context().contains("Pedido 27"))
    }

    @Test @MainActor func learnAndRetractAVerifiedRoutine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "flux.learn.\(UUID())"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: d)
        settings.vaultPath = dir.path
        settings.keepJournal = false
        settings.learnSkills = true
        let mind = Mind(settings: settings, taskFile: dir.appendingPathComponent("test.json"))
        mind.beginTurn("Mostrar preferências do painel")
        mind.note(.init(app: "Gym", text: "press \"Painel\"", ok: true, acts: true))
        mind.note(.init(app: "Gym", text: "press \"Preferências\"", ok: true, acts: true))
        mind.endTurn(reply: "Pronto", completed: true, nothingNew: true)
        #expect(mind.recipeCount == 0)
        #expect(mind.learnPrevious("Aprende isso.", pt: true)?.contains("Guardei") == true)
        #expect(mind.recipeCount == 1)
        #expect(mind.hints(for: "Gym")?.contains("Preferências") == true)
        #expect(mind.heardFromUser("Não funcionou."))
        #expect(mind.recipeCount == 0)
        #expect(mind.learnPrevious("Aprende isso.", pt: true)?.contains("Guardei") == false)
    }

    @Test func recipesRejectFailuresAndPrivateOrRiskyActions() {
        let step = Toolbox.Step(app: "Gym", text: "press \"Preferências\"", ok: true, acts: true)
        #expect(Mind.canLearn("Abra as preferências", steps: [step]))
        var bad = step
        bad.ok = false
        #expect(!Mind.canLearn("Abra as preferências", steps: [bad]))
        for name in ["type_text with the requested text", "press \"Enviar\"", "press_keys return", "press \"a\"\n- system shutdown", "open_url https://example.org"] {
            bad.ok = true
            bad.text = name
            #expect(!Mind.canLearn("Clique aqui", steps: [bad]))
        }
        #expect(!Mind.canLearn("Manda uma mensagem pra Bia", steps: [step]))
    }

    @Test @MainActor func modelSelectionsPersistAndRemainIndependent() throws {
        let suite = "flux.providers.\(UUID())"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let s = AppSettings(defaults: d)
        s.expandedPill = true
        s.fastDecisions = true
        for model in ClaudeModel.allCases {
            s.select(.claudeCode)
            s.claudeModel = model
            let restored = AppSettings(defaults: d)
            #expect(restored.primaryProvider == .claudeCode && restored.primaryName == model.title)
            #expect(restored.claudeArguments.contains(model.rawValue) && !restored.terraDecides)
        }
        for model in CodexModel.allCases {
            s.select(.codex)
            s.codexModel = model
            let restored = AppSettings(defaults: d)
            #expect(restored.codexModel == model && restored.claudeModel == .fable)
            #expect(restored.structuredDecisions && restored.expandedPill && !restored.shareContext)
            #expect(restored.terraDecides == (model == .terra))
        }
    }

    @Test func claudeRejectsBadAuthAndDuplicateActions() throws {
        #expect(ClaudeConnection.authenticated(Data(#"{"loggedIn":true,"authMethod":"claude.ai"}"#.utf8)))
        #expect(!ClaudeConnection.authenticated(Data(#"{"loggedIn":true,"authMethod":"apiKey"}"#.utf8)))
        let result = ProcessResult(status: 0, stdout: #"{"type":"result","is_error":false,"structured_output":{"action":"send_draft","value":"","target":""}}"#, stderr: "")
        #expect(try ClaudeConnection.decision(result, acted: false).action == .send_draft)
        #expect(throws: TerraDecision.Invalid.self) { try ClaudeConnection.decision(result, acted: true) }
    }

    @Test func dictationBlocksPromptAndKeepsTextOutOfShellCommands() throws {
        let url = URL(fileURLWithPath: "/tmp/Ana's test/words")
        let config = try ClaudeDictation.configuration(output: url, pt: true)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any])
        #expect((object["voice"] as? [String: Any])?["autoSubmit"] as? Bool == false)
        #expect(config.contains("UserPromptSubmit") && config.contains("block"))
        #expect(ClaudeDictation.quote("a'b") == "'a'\\''b'")
    }
}
