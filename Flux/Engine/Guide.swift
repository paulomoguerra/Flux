import Foundation

/// "Onde fica o Bluetooth?", "como eu chego em Data e Hora?": the answer is a place on the screen, shown and not pressed.
enum Guide {
    static func pressPrevious(_ text: String) -> Bool {
        ["clica nele", "clica nela", "clica nisso", "clica nesse", "clica nessa", "aperta nele", "aperta nela",
         "clique nele", "clique nela", "click it", "click that", "press it"].contains(QuickCommand.normal(text))
    }

    /// What the user wants to be shown, or nil when the sentence is not asking for a place in the window.
    static func target(in text: String) -> String? {
        let said = QuickCommand.normal(text)
        let patterns = [
            #"^(?:me mostra |me mostre |mostra |mostre |me diz |me diga |me fala |me fale |diz |diga )?(?:onde|aonde) (?:e que |que )?(?:fica|ficam|esta|estao|ta|tem|eu clico (?:pra|para)|eu aperto (?:pra|para)|clico (?:pra|para)|eu|e|acho|encontro|encontra|vejo)\s+(.+)$"#,
            #"^(?:cade|aponta|aponte|circula|circule|destaca|destaque|me mostra|mostra pra mim|point to|circle|highlight|show me|where is|where are|where do i)\s+(.+)$"#,
            #"^como (?:e que )?(?:eu |se |a gente )?(?:chego|chega|vou|faco (?:pra|para)|faz (?:pra|para)|mudo|muda|troco|ativo|desativo|abro|acho|encontro|configuro|ligo|desligo)\s+(?:em |no |na |ate |para )?(.+)$"#,
            #"^how do i\s+(.+)$"#,
            // Wherever it comes in the sentence, "onde fica" is a question: "mostra aí onde fica o Bluetooth".
            #"\b(?:onde|aonde) (?:e que |que )?(?:fica|ficam|esta|estao|ta)\s+(.+)$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
                  let range = Range(match.range(at: 1), in: said) else { continue }
            let target = said[range].replacingOccurrences(of: #"^(?:o|a|os|as|um|uma|the) "#, with: "", options: .regularExpression)
            return target.isEmpty ? nil : target
        }
        return nil
    }

    /// "Me mostra a pasta Downloads" may ask to be shown a place or to have it opened. "Onde" and "como" never ask for a press.
    static func mayMeanOpening(_ text: String) -> Bool { QuickCommand.normal(text).range(of: #"^(?:me mostra|mostra pra mim|show me)\b(?!.*\bonde\b)"#, options: .regularExpression) != nil }

    /// Sounds like a place in an app rather than in the world: "onde fica Paris?" gets an answer in words when the window has
    /// nothing to do with it.
    static func plainlyAboutTheScreen(_ text: String) -> Bool {
        let said = QuickCommand.normal(text)
        return said.range(of: #"^(?:cade|aponta|aponte|circula|circule|destaca|destaque|point to|circle|highlight)|\b(?:clico|aperto|botao|menu|aba|aqui(?! perto)|tela|janela|button|tab|click)\b"#, options: .regularExpression) != nil
    }

    /// "Como eu ativo o modo escuro?" is about the Mac even without naming a button.
    static func asksHow(_ text: String) -> Bool { QuickCommand.normal(text).range(of: #"^(?:como|how do i)\b"#, options: .regularExpression) != nil }

    /// What to look for on a picture, out of "clica na estrela amarela".
    static func visualTarget(in order: String) -> String? {
        let said = QuickCommand.normal(order)
        let pattern = #"^(?:clica|clique|clicar|aperta|aperte|toca|toque|pressiona|pressione|seleciona|selecione|marca|marque|click|press|tap|select)\s+(?:em |no |na |nos |nas |on )?(?:o |a |the )?(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
              let range = Range(match.range(at: 1), in: said), said[range].count <= 60 else { return nil }
        return String(said[range])
    }
}
