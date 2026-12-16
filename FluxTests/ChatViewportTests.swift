import Foundation
import Testing
@testable import Flux

@Suite struct ChatViewportTests {
    private typealias Element = [String: Any]

    /// Same roles and identifiers as WhatsApp for Mac, with invented visible content.
    private func splitWindow(historyY: Int = 0, listY: Int = 0, chat: String = "Ana Souza",
                             jump: Bool = true, offset: Int = 0, reindex: Int = 0) -> [Element] {
        func element(_ index: Int, _ parent: Int, _ role: String, _ id: String?, _ name: String,
                     _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Element {
            var node: Element = ["element_index":index + reindex, "parent_index":parent + reindex,
                                 "role":role, "description":name, "enabled":true,
                                 "frame":["x":x, "y":y + offset, "w":w, "h":h]]
            if let id { node["automation_id"] = id }
            return node
        }
        var nodes = [
            element(16, 0, "AXGroup", "ChatListView_TableView", "Lista de conversas", 603, 40, 515, 1082),
            element(17, 16, "AXButton", nil, "Conversa com Lu", 603, 206 + listY, 515, 69),
            element(18, 16, "AXButton", nil, "Conversa com Ana", 603, 275 + listY, 515, 69),
            element(40, 0, "AXGroup", "ChatMessagesTableView", "\u{200E}Mensagens na conversa com \(chat)", 1119, 40, 681, 1082),
            element(41, 40, "AXStaticText", "WAMessageBubbleTableViewCell", "Uma mensagem.", 1135, 380 + historyY, 228, 59),
            element(42, 40, "AXStaticText", "WAMessageBubbleTableViewCell", "Outra mensagem.", 1135, 480 + historyY, 228, 59),
            element(43, 40, "AXHeading", nil, "Hoje", 1119, 101, 681, 37),
            element(55, 0, "AXTextArea", "ChatBar_ComposerTextView", "Compor mensagem", 1184, 1085, 555, 24)
        ]
        if jump { nodes.append(element(52, 0, "AXButton", nil, "\u{200E}Ir para a mensagem mais recente", 1758, 1025, 32, 32)) }
        return nodes
    }

    @Test func matchesNativeAndBetaApps() {
        #expect(ChatViewport.isWhatsApp(bundle: "net.whatsapp.WhatsApp", app: "WhatsApp"))
        #expect(ChatViewport.isWhatsApp(bundle: nil, app: "\u{200E}WhatsApp"))
        #expect(!ChatViewport.isWhatsApp(bundle: "com.brave.Browser", app: "Brave Browser"))
    }

    @Test(arguments: ["Rola pra baixo a conversa", "Rola pra baixo.", "Rola a conversa com a Ana pra baixo.", "Você pode rolar pra baixo dar um jeito.", "Scroll down"])
    func prefersHistoryOverSidebarAndComposer(_ request: String) throws {
        let view = try #require(ChatViewport(elements: splitWindow(), pane: .init(request: request)))
        #expect(view.row == 40)
        #expect(view.chatName == "Ana Souza")
        #expect(view.jumpToLatest == 52)
        #expect(view.matchesRecipient(in: request))
        #expect(!view.matchesRecipient(in: "Rola a conversa com o Pedro pra baixo"))
        #expect(view.matchesRecipient(in: "Rola a conversa do WhatsApp pra baixo"))
        #expect(ChatViewport.asksForNativeChat("rola a conversa do WhatsApp pra baixo"))
        #expect(!ChatViewport.asksForNativeChat("rola as mensagens no WhatsApp Web"))
    }

    @Test func explicitSidebarAndMissingHistory() throws {
        let pane = ChatViewport.Pane(request: "rola a lista de conversas para baixo")
        let view = try #require(ChatViewport(elements: splitWindow(), pane: pane))
        #expect(view.row == 16 && view.jumpToLatest == nil)
        let listOnly = splitWindow().filter { ($0["element_index"] as? Int) != 40 }
        #expect(ChatViewport(elements: listOnly, pane: .messages) == nil)
        #expect(ChatViewport(elements: splitWindow() + splitWindow(), pane: .messages) == nil)
        #expect(ChatViewport(elements: splitWindow() + [["role":"AXMenu"]], pane: .messages) == nil)
    }

    @Test func positionIsRelativeToChatAndIndependentOfRowNumbers() throws {
        let start = try #require(ChatViewport(elements: splitWindow(), pane: .messages))
        let down = try #require(ChatViewport(elements: splitWindow(historyY: -100, offset: 50, reindex: 3), pane: .messages))
        let up = try #require(ChatViewport(elements: splitWindow(historyY: 100), pane: .messages))
        let sidebar = try #require(ChatViewport(elements: splitWindow(listY: -69, offset: -40), pane: .messages))
        let other = try #require(ChatViewport(elements: splitWindow(historyY: -100, chat: "Ana Prado"), pane: .messages))
        #expect(start.movement(to: down, down: true) == .requested)
        #expect(start.movement(to: down, down: false) == .opposite)
        #expect(start.movement(to: up, down: false) == .requested)
        #expect(start.movement(to: sidebar, down: true) == .stationary)
        #expect(start.movement(to: other, down: true) == .changedChat)
    }

    @Test func newUnrelatedContentDoesNotCountAsAScroll() throws {
        let start = try #require(ChatViewport(elements: splitWindow(), pane: .messages))
        var changed = splitWindow()
        changed[4]["description"] = "Mensagem editada"
        changed[5]["description"] = "Uma reação"
        let after = try #require(ChatViewport(elements: changed, pane: .messages))
        #expect(start.movement(to: after, down: true) == .unknown)
        var empty = splitWindow()
        empty.removeAll { $0["automation_id"] as? String == "WAMessageBubbleTableViewCell" }
        let blank = try #require(ChatViewport(elements: empty, pane: .messages))
        #expect(start.movement(to: blank, down: true) == .unknown)
    }

    @Test func onlyTheSameExplicitDirectionCanShortenTheRoute() {
        let choice = DecisionsAPI.Result(choice: "down", confidence: 0.55, tokens: 466, milliseconds: 250)
        for request in ["Rola pra baixo a conversa", "Rola para baixo.", "Scroll down"] {
            #expect(DecisionsAPI.resolve(choice, apps: [], chatRequest: request)?.value == "down")
        }
        for request in ["Rola para cima", "Não rola para baixo", "Você não tá rolando pra baixo", "Rola pra baixo e envia", "Escreve rola pra baixo"] {
            #expect(DecisionsAPI.resolve(choice, apps: [], chatRequest: request) == nil)
        }
        #expect(DecisionsAPI.resolve(choice, apps: []) == nil)
        let wrong = DecisionsAPI.Result(choice: "click", confidence: 0.55, tokens: 466, milliseconds: 250)
        #expect(DecisionsAPI.resolve(wrong, apps: [], chatRequest: "Rola pra baixo") == nil)
    }

    @Test func unverifiedResultsAreToolFailures() {
        for feedback in [ChatViewport.Feedback.missing, .wrongChat, .changed, .unverified, .unchanged(.messages, down: true), .partial] {
            #expect(!feedback.succeeded && Toolbox.isFailure(feedback.outcome.text))
            #expect(!feedback.message(pt: true).hasPrefix("Rolei a conversa"))
        }
        #expect(!Toolbox.isFailure(ChatViewport.Feedback.moved(.messages, down: true).outcome.text))
    }
}
