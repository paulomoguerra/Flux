import Foundation

/// The native WhatsApp app exposes two scrollable AXGroups. Its AXTextArea is the
/// composer, not the history. Never infer which pane moved from a changed window title.
struct ChatViewport {
    enum Pane {
        case messages, chats

        init(request: String) {
            let words = QuickCommand.normal(request)
            let list = #"\b(?:lista (?:das? |de )?(?:conversas|chats)|barra lateral|chat list|list of (?:chats|conversations)|sidebar)\b"#
            self = words.range(of: list, options: .regularExpression) == nil ? .messages : .chats
        }
    }

    /// An explicit app name must not send Page Down to whichever other app happens to have focus.
    static func asksForNativeChat(_ request: String) -> Bool {
        let text = QuickCommand.normal(request)
        guard !text.contains("whatsapp web"), !text.contains("whats app web") else { return false }
        return text.contains(/\b(?:whats ?app|zapzap|zap)\b/) &&
            text.contains(/\b(?:conversa|conversas|mensagens|chat|chats|messages|conversation)\b/)
    }

    /// Corroborate a reversible one-step scroll only. Never route a request on this value alone.
    static func explicitDirection(_ request: String) -> String? {
        let text = QuickCommand.normal(request)
        guard let match = text.wholeMatch(of: /(?:rola|role|rolar|scroll) (?:a conversa |o chat |the chat )?(?:para |pra )?(baixo|cima|up|down)(?: a conversa| o chat| the chat)?/) else { return nil }
        return ["baixo", "down"].contains(String(match.1)) ? "down" : "up"
    }

    enum Movement: Equatable { case requested, opposite, stationary, unknown, changedChat }
    enum Feedback: Equatable {
        case moved(Pane, down: Bool)
        case latest, unchanged(Pane, down: Bool), unverified, changed, missing, wrongChat, partial
        var succeeded: Bool {
            switch self {
            case .moved, .latest: true
            default: false
            }
        }

        func message(pt: Bool) -> String {
            switch self {
            case .moved(let pane, let down):
                let name = pt ? (pane == .messages ? "a conversa" : "a lista de conversas") : (pane == .messages ? "the conversation" : "the chat list")
                return pt ? "Rolei \(name) para \(down ? "baixo" : "cima")." : "Scrolled \(name) \(down ? "down" : "up")."
            case .latest: return pt ? "Cheguei à mensagem mais recente." : "Reached the latest message."
            case .unchanged(let pane, let down):
                let name = pt ? (pane == .messages ? "A conversa" : "A lista") : (pane == .messages ? "The conversation" : "The list")
                return pt ? "\(name) não se moveu. Talvez já esteja no \(down ? "fim" : "início")." : "\(name) didn't move. It may already be at the \(down ? "bottom" : "top")."
            case .changed: return pt ? "A conversa ou a janela mudou. Parei." : "The chat or window changed. I stopped."
            case .wrongChat: return pt ? "A conversa aberta não corresponde ao nome pedido. Não rolei." : "The open chat doesn't match the requested name. I didn't scroll."
            case .missing: return pt ? "Não encontrei a área de rolagem do WhatsApp." : "I couldn't find the scrollable WhatsApp pane."
            case .unverified: return pt ? "Não consegui confirmar a rolagem no WhatsApp." : "I couldn't verify the scroll in WhatsApp."
            case .partial: return pt ? "Rolei parte da conversa, mas não confirmei que cheguei ao limite." : "I scrolled partway but couldn't verify the end."
            }
        }

        var outcome: ToolOutcome {
            let english = message(pt: false)
            return ToolOutcome(text: succeeded ? english : "Could not scroll: \(english)", chatScroll: self)
        }
    }

    let pane: Pane
    let row: Int
    let chatName: String?
    let jumpToLatest: Int?
    /// Short-lived local fingerprints. Never send message bodies anywhere to verify scrolling.
    private let marks: [Int: [Int]]
    private let height: Int

    static func isWhatsApp(bundle: String?, app: String) -> Bool {
        let id = bundle?.lowercased() ?? ""
        return id == "net.whatsapp.whatsapp" || id == "net.whatsapp.whatsapp-beta" ||
            ["whatsapp", "whatsapp beta"].contains(AppIndex.fold(app).trimmingCharacters(in: .whitespaces))
    }

    init?(elements: [[String: Any]], pane: Pane) {
        typealias Element = [String: Any]
        func index(_ node: Element) -> Int? { (node["element_index"] as? NSNumber)?.intValue }
        func label(_ node: Element) -> String {
            for key in ["description", "title", "label"] {
                if let raw = node[key] as? String, !raw.isEmpty { return TreeParser.visible(raw) }
            }
            return ""
        }
        func frame(_ node: Element) -> CGRect? {
            guard let data = node["frame"] as? [String: Any], let x = data["x"] as? NSNumber, let y = data["y"] as? NSNumber,
                  let w = (data["w"] ?? data["width"]) as? NSNumber, let h = (data["h"] ?? data["height"]) as? NSNumber else { return nil }
            return CGRect(x: x.doubleValue, y: y.doubleValue, width: w.doubleValue, height: h.doubleValue)
        }
        guard !elements.contains(where: { ["AXMenu", "AXSheet", "AXDialog"].contains($0["role"] as? String ?? "") }) else { return nil }
        let containers = elements.filter { element in
            guard let role = element["role"] as? String, ["AXGroup","AXScrollArea","AXTable","AXList"].contains(role),
                  element["enabled"] as? Bool != false, let box = frame(element) else { return false }
            return box.height >= 100 && box.width >= 100
        }
        let identifier = pane == .messages ? "ChatMessagesTableView" : "ChatListView_TableView"
        var matches = containers.filter { $0["automation_id"] as? String == identifier }
        if matches.isEmpty, pane == .messages {
            matches = containers.filter { element in
                let actions = element["actions"] as? [String] ?? []
                return actions.contains("AXScrollDownByPage") && Screen(headings: [label(element)]).chatName != nil
            }
        }
        guard matches.count == 1, let group = matches.first, let root = index(group), let viewport = frame(group) else { return nil }
        self.pane = pane
        row = root
        chatName = pane == .messages ? Screen(headings: [label(group)]).chatName : nil
        height = Int(viewport.height)
        let jumpNames = ["ir para a mensagem mais recente", "ir para a ultima mensagem", "scroll to bottom", "jump to latest message", "go to latest message", "scroll to latest message", "jump to bottom"]
        let buttons = elements.filter { element in
            guard pane == .messages, element["role"] as? String == "AXButton", element["enabled"] as? Bool != false,
                  let box = frame(element), viewport.contains(CGPoint(x: box.midX, y: box.midY)),
                  box.midY > viewport.midY, box.width <= 90, box.height <= 90 else { return false }
            return jumpNames.contains(QuickCommand.normal(label(element)))
        }
        jumpToLatest = buttons.count == 1 ? index(buttons[0]) : nil

        // Use the selected pane's hierarchy. Row numbers are assigned anew on every read.
        var descendants: Set<Int> = [root]
        var positions: [Int:[Int]] = [:]
        for node in elements {
            guard let parent = (node["parent_index"] as? NSNumber)?.intValue, descendants.contains(parent),
                  let number = index(node), let role = node["role"] as? String else { continue }
            descendants.insert(number)
            guard let box = frame(node), viewport.intersects(box), box.height >= 8,
                  !["AXHeading","AXScrollBar","AXTextArea","AXTextField","AXGroup"].contains(role) else { continue }
            let name = label(node)
            guard !name.isEmpty else { continue }
            var hash = Hasher()
            hash.combine(role)
            hash.combine(name)
            positions[hash.finalize(), default: []].append(Int((box.minY - viewport.minY).rounded()))
        }
        marks = positions
    }

    func matchesRecipient(in request: String) -> Bool {
        guard pane == .messages else { return true }
        let phrase = QuickCommand.normal(request)
        let pattern = /\b(?:conversa com|chat com|conversa (?:do|da)|chat with|conversation with) (?:o |a )?(.+?)(?: (?:pra |para |pro )?(?:baixo|cima|fim|topo)| (?:up|down|no whatsapp|no zap|ate o fim|ate o final)|$)/
        guard let name = phrase.firstMatch(of: pattern)?.1 else { return true }
        if ["whatsapp", "whats app", "zap", "zapzap"].contains(String(name)) { return true }
        guard let chatName else { return false }
        return Screen.mayBe(String(name), chatName)
    }

    func movement(to next: Self, down: Bool) -> Movement {
        guard pane == next.pane, chatName == next.chatName, height == next.height else { return .changedChat }
        guard !marks.isEmpty, !next.marks.isEmpty else { return .unknown }
        if marks == next.marks { return .stationary }
        var forward = 0, backward = 0
        for (key, ys) in marks {
            guard ys.count == 1, let other = next.marks[key], other.count == 1 else { continue }
            let change = (ys[0] - other[0]) * (down ? 1 : -1)
            if change >= 3 { forward += 1 }
            if change <= -3 { backward += 1 }
        }
        if backward > 0 { return forward == 0 ? .opposite : .unknown }
        if forward > 0 { return .requested }
        // A jump may replace every visible bubble, leaving no anchor in common.
        if down && jumpToLatest != nil && next.jumpToLatest == nil && Set(marks.keys).isDisjoint(with: next.marks.keys) {
            return .requested
        }
        return .unknown
    }
}
