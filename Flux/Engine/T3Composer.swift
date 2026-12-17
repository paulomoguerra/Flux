import Foundation

/// The submit arrow changes its action while the T3 agent is working. Its position
/// can also hold Stop or a microphone, so never use a coordinate or an unscoped key.
enum T3Composer {
    static func isT3(_ bundle: String?) -> Bool {
        #if DEBUG
        if bundle == "io.github.paulomoguerra.fluxgym", ProcessInfo.processInfo.environment["FLUX_ONLY_APP"] == bundle,
           ProcessInfo.processInfo.environment["FLUX_GYM_T3"] == "1" { return true }
        #endif
        return bundle?.lowercased() == "com.t3tools.t3code"
    }

    static func requestsSend(_ text: String) -> Bool {
        guard !text.contains(where: { "?\"“”".contains($0) }), !Negation.refuses(text) else { return false }
        let words = QuickCommand.normal(text)
        if AppIndex.fold(text).contains(/^(?:da pra|can you|could you)\b/) { return false }
        return words.wholeMatch(of: /(?:(?:clica|clique|clicar|aperta|aperte|apertar|pressiona|pressione|toca|click|press)(?: em| no| na| o| a| on| the)? (?:botao (?:de )?)?)?(?:envia|envie|enviar|manda|mande|mandar|send|submit)(?: (?:a )?mensagem| o texto| o pedido| isso| isso ai| it| the message)?/) != nil
            || asksForQueue(text)
            || words.wholeMatch(of: /(?:clica|clique|aperta|aperte|toca|pressiona) (?:na |a )?(?:seta|setinha) (?:pra cima|para cima|de enviar)(?: (?:pra|para) enviar)?|(?:press|click) (?:on )?(?:the )?up arrow/) != nil
    }

    private static let line = #"(?:n[ao]|pr[ao]|para a|d[ao]|in the|to the|on the) (?:fila|queue)"#

    /// "Coloca na fila", "manda queued", "enfileira isso": what is written, after what the agent is doing now.
    static func asksForQueue(_ text: String) -> Bool {
        guard !text.contains("?"), !Negation.refuses(text) else { return false }
        let words = QuickCommand.normal(text), it = #"(?: (?:isso|isso ai|essa|ela|a mensagem|essa mensagem|o texto|uma mensagem|mensagem|it|this|the message))?"#
        return [#"^(?:coloca|coloque|poe|ponha|bota|bote|deixa|joga|adiciona|manda|mande|envia|envie|put|add|send)\#(it) \#(line)$"#,
                #"^(?:manda|mande|mandar|envia|envie|enviar|deixa|send)\#(it)(?: como| as)? (?:queued|queue|enfileirad[ao]|em fila)$"#,
                #"^(?:enfileira|enfileire|enfileirar|queue)\#(it)$"#,
                #"^(?:clica|clique|aperta|aperte|click|press)(?: em| no| na| on| the)*(?: botao)?(?: de| da)? (?:queue|fila|enfileirar)(?: message)?$"#]
            .contains { words.range(of: $0, options: .regularExpression) != nil }
    }

    /// "Escreve revisa os testes e coloca na fila", "coloca na fila: revisa os testes": the message, when it is to go out at once.
    static func dictated(_ text: String) -> String? {
        guard !Negation.refuses(text) else { return nil }
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let queue = #"(?:coloca|coloque|p[oõ]e|ponha|bota|bote|deixa|joga|adiciona|manda|mande|envia|envie|put|add)(?:\s+(?:isso|ela|it|this))?\s+(?:n[ao]|pr[ao]|para a|in the|to the)\s+(?:fila|queue)"#
        func body(_ words: Substring) -> String? {
            let words = words.trimmingCharacters(in: CharacterSet(charactersIn: " ,:\"“”"))
            return words.count > 1 ? words.prefix(1).uppercased() + words.dropFirst() : nil
        }
        if let head = said.range(of: #"(?i)^(?:\#(queue)|enfileir[ae]|queue)(?:\s*[:,]\s*|\s+(?:o seguinte|assim)[:,\s]+)"#, options: .regularExpression) {
            return body(said[head.upperBound...])
        }
        guard let tail = said.range(of: #"(?i)[,.\s]+(?:e|and)\s+(?:j[aá]\s+|depois\s+)?(?:\#(queue)|enfileir[ae]|queue\s+it|envi[ae]|mand[ae]|send(?:\s+it)?)[\s.!]*$"#, options: .regularExpression) else { return nil }
        return ChatContext.literal(String(said[..<tail.lowerBound]))
    }

    /// A model may say "send" only when the user said something of the kind.
    static func mayMeanSending(_ text: String) -> Bool {
        guard !Negation.refuses(text) else { return false }
        return AppIndex.fold(text).contains(/\b(?:envi(?:a|e|ar)|mand(?:a|e|ar)|fila|queued?|enfileir(?:a|e|ar)|send|submit|fala|fale|diz|diga|pede|peca|pergunta|pergunte|responde|responda|tell|ask|seta|setinha)\b/)
    }

    enum Action: Equatable {
        case send, queue, steer, edit
        init?(_ label: String) {
            switch AppIndex.fold(label).trimmingCharacters(in: .whitespacesAndNewlines) {
            case "submit message", "send message", "enviar mensagem", "send", "enviar": self = .send
            case "queue message", "enfileirar mensagem": self = .queue
            case "steer message", "direcionar com a mensagem": self = .steer
            case "compact and send", "compactar e enviar": self = .send
            case "update queued message", "atualizar mensagem na fila": self = .edit
            default: return nil
            }
        }

        func reply(pt: Bool) -> String {
            switch self {
            case .send: return pt ? "Enviei no T3 Code." : "Sent in T3 Code."
            case .queue: return pt ? "Coloquei a mensagem na fila do T3 Code." : "Queued the message in T3 Code."
            case .edit: return pt ? "Atualizei a mensagem que estava na fila do T3 Code." : "Updated the queued message in T3 Code."
            case .steer: return pt ? "Enviei para a tarefa em andamento no T3 Code." : "Sent to the active task in T3 Code."
            }
        }
    }

    /// T3 Code already holds this message, or will not take one now. Sending it another way would send it twice.
    static func isHeld(_ screen: Screen) -> Bool {
        screen.controls.contains { control in
            guard control.role == "Button", !control.isNamedInside else { return false }
            return !control.isEnabled && Action(control.label) != nil
                || AppIndex.fold(control.label).contains(/^(?:sending when ready|submitting message|updating queued message|preparing worktree|environment disconnected|envio quando|enviando|atualizando a mensagem|preparando|ambiente desconectado)/)
        }
    }

    /// What is attached goes only with the button.
    static func hasAttachments(_ screen: Screen) -> Bool {
        screen.controls.contains { $0.role == "Button" && AppIndex.fold($0.label).contains(/^(?:remove|remover) .*(?:attachment|anexo|image|imagem|file|arquivo|\.\w{2,4}$)/) }
    }

    static func button(in screen: Screen, beside field: Screen.Control) -> (Screen.Control, Action)? {
        guard let editor = field.frame, !editor.isEmpty else { return nil }
        let matches = screen.controls.compactMap { control -> (Screen.Control, Action)? in
            guard control.role == "Button", control.isEnabled, !control.isNamedInside,
                  let action = Action(control.label), let bounds = control.frame, !bounds.isEmpty,
                  bounds.midX >= editor.midX, bounds.midX <= editor.maxX + 90,
                  bounds.midY >= editor.minY - 6, bounds.midY <= editor.maxY + 88 else { return nil }
            return (control, action)
        }
        return matches.count == 1 ? matches.first : nil
    }
}
