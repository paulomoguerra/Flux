import Testing
import Foundation
@testable import Flux

@Suite struct ConversationContinuityTests {
    @Test func questionsDoNotIncludeTheVerbInTheName() {
        let body = "Que horas posso chegar lá?"
        #expect(Dictated.read("Escreve uma mensagem pra ela perguntando que horas posso chegar lá.") == Dictated(to: nil, text: body, sends: false))
        #expect(Dictated.read("Escreve uma mensagem pra Ana perguntando que horas posso chegar lá.") == Dictated(to: "Ana", text: body, sends: false))
        #expect(ChatContext.question("No WhatsApp na conversa com a Ana pergunta que horas posso chegar lá") == Dictated(to: "Ana", text: body, sends: false))
        #expect(ChatContext.question("Não escreve uma mensagem pra Ana perguntando que horas posso chegar lá") == nil)
        #expect(ChatContext.question("Pergunta que horas são") == nil)
        #expect(ChatContext.question("Escreve uma mensagem para ela perguntando se pode vir.")?.text == "Pode vir?")
    }

    @Test func localCorrectionsAreScopedAndLiteral() {
        let draft = "Posso levar a Ana lá?"
        #expect(ChatContext.Edit.read("Apaga o lá.")?.applying(to: draft) == "Posso levar a Ana?")
        #expect(ChatContext.Edit.read("Troca Ana por Bia.")?.applying(to: draft) == "Posso levar a Bia lá?")
        #expect(ChatContext.Edit.read("Tira a última palavra")?.applying(to: draft) == "Posso levar a Ana?")
        #expect(ChatContext.Edit.read("Apaga o lá")?.applying(to: "Lá ou lá?") == nil)
        #expect(ChatContext.Edit.read("Apaga o lá")?.applying(to: "Olá!") == nil)
        #expect(ChatContext.Edit.read("Não apaga o lá") == nil)
        #expect(ChatContext.Edit.read("Apaga o lá?") == nil)
    }

    @Test func assistantFieldsAreNotSearchBoxesOrChatRecipients() throws {
        let target = Toolbox.Target(pid: 1, windowID: 33, appName: "Demo", bundleID: "app.openbot.desktop")
        var screen = Screen(title: "Teste", controls: [
            .init(row: 1, role: "SearchField", label: "Escreva para Teste"),
            .init(row: 3, role: "TextArea", label: "Escreva para Teste")])
        let (anchor, field) = try #require(ChatContext.editor(in: screen, window: target))
        #expect(field.row == 3)
        screen.controls.append(.init(row: 4, role: "TextArea", label: "Message Projeto"))
        #expect(ChatContext.editor(in: screen, window: target) == nil)
        screen.controls.remove(at: 1)
        let different = try #require(ChatContext.editor(in: screen, window: target))
        #expect(!anchor.matches(different.0))
        #expect(ChatContext.literal("Escreve, qual o status de hoje?") == "Qual o status de hoje?")
        #expect(ChatContext.startsDictation("Nesse chat escreve assim."))
        #expect(ChatContext.literal("Nesse chat escreve assim.") == nil)
        #expect(ChatContext.literal("Escreve uma mensagem pra ela") == nil)
    }

    @Test func recorderAndPlaybackAreDifferentActions() throws {
        let id = "ChatBar_VoiceMessageButton"
        #expect(VoiceNote.isRecorder(id: id, label: ""))
        #expect(VoiceNote.isRecorder(id: "", label: "Mensagem de voz"))
        for request in ["Aperta play no áudio dele.", "É apertar play no áudio que ele me mandou.", "Play", "Toca o áudio de 30 segundos"] {
            let intent = try #require(VoiceNote.request(request, inWhatsApp: true))
            #expect(!intent.own)
            #expect(!VoiceNote.asksToRecord(request))
        }
        #expect(VoiceNote.request("Aperta play no áudio do João Lima no WhatsApp.", inWhatsApp: false)?.sender == "joao lima")
        #expect(VoiceNote.request("Toca meu áudio", inWhatsApp: true)?.own == true)
        #expect(VoiceNote.request("Play", inWhatsApp: false) == nil)
        for phrase in ["Não é para gravar", "Não toca o áudio", "Quando pedi para tocar o áudio ele gravou", "Play no vídeo", "Play no Spotify"] {
            #expect(VoiceNote.request(phrase, inWhatsApp: true) == nil)
            #expect(!VoiceNote.asksToRecord(phrase))
        }
        #expect(VoiceNote.asksToRecord("Grava uma mensagem de voz."))
    }

    @Test func nativeWhatsAppStructureChoosesLatestReceivedNoteOnly() throws {
        func node(_ row: Int, _ parent: Int, _ label: String, _ y: Int, id: String = "WAMessageBubbleTableViewCell", role: String = "AXStaticText") -> [String: Any] {
            ["element_index": row, "parent_index": parent, "role": role, "automation_id": id, "description": label,
             "frame": ["x": 100, "y": y, "w": 300, "h": 60], "enabled": true, "actions": ["AXPress"]]
        }
        var group = node(40, 0, "Mensagens na conversa com Ana", 0, id: "ChatMessagesTableView", role: "AXGroup")
        group["frame"] = ["x": 90, "y": 10, "w": 500, "h": 800]
        let label = "\u{200E}Mensagem de voz, \u{200E}Duração: 30 segundos, ontem às 20:28"
        let nodes = [group, node(41, 40, "Mensagem de voz, Duração: 1 minuto e 14 segundos, ontem", 32),
            node(42, 40, label, 200), node(43, 40, "Sua mensagem de voz, Duração: 15 segundos, hoje", 330),
            node(44, 40, label, 920), node(45, 0, label, 475), node(46, 40, "Play", 550),
            node(47, 0, "Mensagem de voz", 740, id: "ChatBar_VoiceMessageButton", role: "AXButton")]
        let notes = VoiceNote.read(nodes)
        #expect(notes.map(\.row) == [41, 42, 43])
        let request = VoiceNote.Request()
        let chosen = try #require(VoiceNote.select(request, in: notes))
        #expect(chosen.row == 42)
        #expect(VoiceNote.select(.init(own: true), in: notes)?.row == 43)
        #expect(VoiceNote.select(.init(seconds: 74), in: notes)?.row == 41)
        #expect(VoiceNote.select(.init(seconds: 15), in: notes) == nil)
        #expect(VoiceNote.select(request, in: notes + [chosen]) == nil)
        #expect(!chosen.confirmed(by: Screen(controls: [.init(row: 47, role: "Button", label: "Mensagem de voz")])))
        #expect(chosen.confirmed(by: Screen(controls: [.init(row: 50, role: "Button", label: "Pausar áudio")])))
        let tree = "- [42] AXStaticText (Mensagem de voz) [actions=[press]]\n- [47] AXButton (Mensagem de voz) [actions=[press]]"
        let parsed = TreeParser.parse(tree, elements: nodes)
        #expect(parsed.rows[42]?.automationID == "WAMessageBubbleTableViewCell")
        #expect(parsed.rows[47]?.automationID == "ChatBar_VoiceMessageButton")
    }

    @Test @MainActor func taskMemoryRetainsAnActionAcrossChatter() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "flux.session.\(UUID())"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: d)
        settings.vaultPath = dir.path
        settings.keepJournal = false
        settings.rememberThings = true
        let mind = Mind(settings: settings, taskFile: dir.appendingPathComponent("tasks.json"))
        mind.beginTurn("Na conversa com a Ana pergunta que horas posso chegar", activeApp: "WhatsApp")
        mind.note(.init(app: "WhatsApp", text: "type_text with the requested text", ok: true, acts: true))
        mind.endTurn(reply: "Escrevi para Ana.", completed: true)
        for i in 0..<4 {
            mind.beginTurn("Oi de novo \(i)")
            mind.endTurn(reply: "Olá.", completed: true)
        }
        #expect(mind.tasks.recall("Onde paramos?", pt: true)?.contains("Escrevi para Ana") == true)
        #expect(mind.tasks.recall("Qual foi a última mensagem?", pt: true)?.contains("Escrevi para Ana") == true)
        #expect(mind.tasks.context().contains("Escrevi para Ana"))
        #expect(mind.remember("Minha cor favorita é azul") == "Saved.")
        #expect(mind.savedAnswer(to: "Qual é a minha cor favorita?", pt: true)?.contains("azul") == true)
        #expect(mind.savedAnswer(to: "Qual é a minha comida favorita?", pt: true) == nil)
        #expect(!settings.shareContext)
    }
}
