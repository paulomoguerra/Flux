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
            || words.wholeMatch(of: /(?:clica|clique|aperta|aperte|toca|pressiona) (?:na |a )?(?:seta|setinha) (?:pra cima|para cima|de enviar)(?: (?:pra|para) enviar)?|(?:press|click) (?:on )?(?:the )?up arrow/) != nil
    }

    enum Action: Equatable {
        case send, queue, steer
        init?(_ label: String) {
            switch AppIndex.fold(label).trimmingCharacters(in: .whitespacesAndNewlines) {
            case "submit message", "send message", "enviar mensagem", "send", "enviar": self = .send
            case "queue message", "enfileirar mensagem": self = .queue
            case "steer message", "direcionar com a mensagem": self = .steer
            default: return nil
            }
        }

        func reply(pt: Bool) -> String {
            switch self {
            case .send: return pt ? "Enviei no T3 Code." : "Sent in T3 Code."
            case .queue: return pt ? "Coloquei a mensagem na fila do T3 Code." : "Queued the message in T3 Code."
            case .steer: return pt ? "Enviei para a tarefa em andamento no T3 Code." : "Sent to the active task in T3 Code."
            }
        }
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
