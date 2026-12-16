import Foundation

/// The player's full screen is distinct from the browser window's native full screen.
enum VideoFullscreen {
    enum Intent: Equatable { case enter, exit, explain }
    enum State: Equatable { case normal, full, unknown }

    static func intent(_ request: String) -> Intent? {
        let text = QuickCommand.normal(request)
        guard text.contains("screen") || text.contains("tela") || text.contains("ecra") else { return nil }
        let name = #"(?:full[ -]?screen|tela (?:cheia|inteira)|ecra (?:inteiro|completo))"#
        guard text.range(of: name, options: .regularExpression) != nil else { return nil }
        if text.range(of: #"^(?:eu (?:peco|pedi|falei|digo)|quando (?:eu |ele |o flux )|por ?que |ele nao consegue|o flux nao|why |when i |i asked |i told )"#, options: .regularExpression) != nil {
            return .explain
        }
        guard !Negation.refuses(request) else { return nil }
        let lead = #"^(?:clica (?:em |no |na )?|clique (?:em |no |na )?|click (?:on )?)?"#
        let exit = #"(?:sai|saia|sair|saiam|tira|tire|tirar|tiro|desliga|desative|desativa|fecha|exit|leave|close|get out of|take the video out of)"#
        let object = #"(?: (?:o |esse |este )?video)?(?: (?:do|da|de|o|a|the))?(?: modo(?: de)?)? "#
        let suffix = #"(?: (?:do video|no youtube|do youtube|do player))?(?: (?:clicando|(?:apertando|pressionando|com|usando)(?: na| a)?(?: tecla)? (?:esc|escape)))?$"#
        if text.range(of: lead + exit + object + name + suffix, options: .regularExpression) != nil { return .exit }
        let enter = #"(?:(?:coloca|coloque|bota|poe|deixa|abre|ativa|entra|muda)(?: (?:o |esse |este )?video)?(?: em| no| na| para| pra)?(?: modo(?: de)?)? )?"#
        if text.range(of: lead + enter + name + #"(?: (?:do video|no youtube))?$"#, options: .regularExpression) != nil { return .enter }
        return nil
    }

    static func isPlayer(_ screen: Screen) -> Bool {
        let labels = screen.headings + screen.controls.filter { $0.role == "Group" }.map(\.label)
        if labels.contains(where: { AppIndex.fold($0).contains("youtube video player") || AppIndex.fold($0).contains("player de video do youtube") }) { return true }
        if Screen.words(screen.title).contains("youtube"), screen.texts.contains("YouTube Video Player") { return true }
        guard SafetyGate.isBrowser(screen.app) else { return false }
        return Screen.words(screen.title).contains("youtube")
            || labels.contains { AppIndex.fold($0).contains("video player") || AppIndex.fold($0).contains("player de video") }
    }

    /// Match the player's accessible button name, never text in a title or an unrelated link.
    static func button(_ state: State, on screen: Screen) -> Screen.Control? {
        let choices = screen.controls.filter { item in
            guard item.isEnabled, !item.isNamedInside, item.role == "Button" || item.role == "ToggleButton" else { return false }
            let label = AppIndex.fold(item.label.components(separatedBy: " – ")[0])
                .replacingOccurrences(of: #"\s*(?:\(f\)|(?:atalho do teclado|keyboard shortcut)[: ]+f)\s*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch state {
            case .full:
                return label.range(of: #"^(?:exit full[ -]?screen|sair d[ao] (?:modo (?:de )?)?(?:tela (?:inteira|cheia)|ecra (?:inteiro|completo)))$"#, options: .regularExpression) != nil
            case .normal:
                return ["full screen", "fullscreen", "tela cheia", "tela inteira", "ecra inteiro", "ecra completo"].contains(label)
            case .unknown: return false
            }
        }
        return choices.count == 1 ? choices[0] : nil
    }

    static func state(_ screen: Screen) -> State {
        let exit = button(.full, on: screen)
        let enter = button(.normal, on: screen)
        if exit == nil && enter == nil {
            let names = screen.headings + screen.controls.filter { $0.role == "Group" }.map(\.label)
            if names.contains(where: { label in
                let name = AppIndex.fold(label)
                return name.contains("player de video do youtube em tela cheia") || name.contains("youtube video player in full screen")
            }) { return .full }
            if names.contains(where: { ["player de video do youtube", "youtube video player"].contains(AppIndex.fold($0)) }) {
                return .normal
            }
        }
        guard (exit == nil) != (enter == nil) else { return .unknown }
        return exit == nil ? .normal : .full
    }
}
