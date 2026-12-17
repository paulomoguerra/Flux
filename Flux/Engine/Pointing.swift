import Foundation

/// Finds what a request points at without saying its whole name: "clica no primeiro resultado", "clica na foto", "fecha essa janelinha".
/// It goes by the kind of thing, its place on the window and the usual names of common buttons. Nil when the choice is not clear.
enum Pointing {
    static func target(in request: String, on screen: Screen) -> Screen.Control? {
        guard !request.contains("?"), !Negation.refuses(request), Clauses.orders(request, isCommand: { _ in false }).count == 1 else { return nil }
        let said = words(QuickCommand.normal(request))
        guard let verb = said.first else { return nil }
        let object = Array(said.dropFirst().drop { filler.contains($0) })
        guard !object.isEmpty else { return nil }

        let controls = screen.controls.filter { $0.isEnabled && $0.frame != nil && $0.role != "Heading" }
        let barRows = browserBars(controls, app: screen.app)
        let bars = controls.filter { barRows.contains($0.row) }, page = controls.filter { !barRows.contains($0.row) }

        let found: Screen.Control?
        if verbs.contains(verb) {
            found = kind(object, controls, bars, page, screen)
        } else if verb == "fechar", object.contains(where: popups.contains), object.allSatisfy({ popups.contains($0) || filler.contains($0) }) {
            // Only a box inside the window. "Fecha a janela" and "fecha o Safari" are something else.
            found = named(["fechar"], partly: true, in: page)
        } else { found = nil }
        return found.flatMap { mayPress($0, request, said) ? $0 : nil }
    }

    /// Whether the request goes by place or kind alone: "o segundo vídeo", "o link". When that is not on the window, a guess would press
    /// something else, so it is looked for again and never left to a model.
    static func isByPlace(_ request: String) -> Bool {
        let said = words(QuickCommand.normal(request))
        guard let verb = said.first, verbs.contains(verb) else { return false }
        let object = said.dropFirst().filter { !filler.contains($0) && !surroundings.contains($0) }
        if object.contains(where: { ordinal($0) != nil }) && object.contains(where: { nouns[$0] != nil }) { return true }
        return object.count == 1 && [.video, .result, .link, .image].contains(nouns[object[object.startIndex]])
    }

    // MARK: - Choosing

    private enum Kind { case video, result, link, image, button, tab, item, message, option, field }

    private static func kind(_ object: [String], _ controls: [Screen.Control], _ bars: [Screen.Control], _ page: [Screen.Control], _ screen: Screen) -> Screen.Control? {
        let reach = object.contains(where: browserWords.contains) ? controls : page
        guard let at = object.firstIndex(where: { nouns[$0] != nil }), let kind = nouns[object[at]] else {
            // Back and Reload are in the browser's own bar, so a name the page does not have may be one of those, if it is said whole.
            return named(object, partly: true, in: reach) ?? named(object, partly: false, in: bars)
        }

        // A number counts only next to the kind: "vídeo do iPhone 17" is not the seventeenth.
        let after = object[(at + 1)...].drop { ["numero", "number"].contains($0) }.first
        let place = ordinal(object[0]) ?? after.flatMap(ordinal)
        var rest = object.enumerated().filter { $0.offset != at && !filler.contains($0.element) && !surroundings.contains($0.element) }.map { $0.element }
        if let place { rest.removeAll { ordinal($0) == place } }
        if kind == .result { rest.removeAll { $0 == "pesquisar" } }

        // With a position but no title, only inspect links until the requested distinct video is reached.
        // A thumbnail and its title can both be links to the same video.
        if rest.isEmpty, let place, place > 0, kind == .video || kind == .result && videoSite(screen) {
            var found: [Screen.Control] = []
            let onSite = videoSite(screen)
            for link in inOrder(reach.filter({ $0.role == "Link" })) where isVideo(link.label, onSite: onSite) {
                if !duplicate(link, in: found) { found.append(link) }
                if found.count == place { return link }
            }
            if !found.isEmpty { return nil }
        }

        // The kind may be part of a name: "curtir o vídeo" is the button "Like this video", not the video.
        if let control = named(object, partly: place == nil && !rest.isEmpty, in: reach) { return control }

        let all = kind == .tab && rest.isEmpty && !bars.isEmpty ? bars : reach
        let ordered = inOrder(things(kind, in: all, named: !rest.isEmpty, screen))
        let exact = rest.isEmpty || place != nil ? [] : ordered.filter { name($0) == rest }
        let fitting = rest.isEmpty ? ordered : exact.isEmpty ? ordered.filter { has(rest, name($0)) } : exact
        if let place {
            let each = distinct(fitting)
            return place == last ? each.last : each.indices.contains(place - 1) ? each[place - 1] : nil
        }
        // "Compartilhar o vídeo", "o play do vídeo": what is asked for is the button.
        if fitting.isEmpty, !rest.isEmpty, rest.allSatisfy({ synonyms[$0] != nil }) { return named(rest, partly: true, in: page) }
        if rest.isEmpty, kind == .video {
            if let player = page.first(where: isPlayer) { return player }
            return hasPlayer(screen) ? nil : fitting.first
        }
        if rest.isEmpty, kind == .image { return biggest(fitting) }
        return rest.isEmpty ? one(fitting) : clearest(fitting, in: page)
    }

    private static func things(_ kind: Kind, in controls: [Screen.Control], named: Bool, _ screen: Screen) -> [Screen.Control] {
        func role(_ roles: String...) -> [Screen.Control] { controls.filter { roles.contains($0.role) } }
        let onVideoSite = videoSite(screen)
        // Titles and results come below the search box; the menu of the site is beside it or above.
        let top = controls.filter { $0.isField && has(["pesquisar"], name($0)) }.map { box($0).maxY }.min() ?? -.infinity
        let links = role("Link").filter { box($0).minY >= top }
        let titles = links.filter { $0.label.split(whereSeparator: \.isWhitespace).count >= 4 }
        switch kind {
        case .video:
            let timed = role("Link").filter { isVideo($0.label, onSite: onVideoSite) }
            return timed.isEmpty && onVideoSite && !hasPlayer(screen) ? titles.filter { !isVideoMetadata($0.label) } : timed
        case .result:
            if onVideoSite { return things(.video, in: controls, named: named, screen) }
            let addressed = links.filter { $0.label.range(of: #"https?://| › |\b[a-z0-9-]+\.(?:com|org|net|gov|edu|br|io)\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
            return [addressed, role("Row", "Cell"), titles].first { !$0.isEmpty } ?? []
        case .link: return role("Link")
        // Icons and emoji are images too, but nobody calls them a photo.
        case .image: return role("Image").filter { named || min(box($0).width, box($0).height) >= 40 }
        case .button: return role("Button", "PopUpButton", "MenuButton", "CheckBox")
        case .tab: return role("RadioButton")
        case .item: return role("Row", "Cell", "MenuItem")
        case .message: return role("Row", "Cell")
        case .option: return role("MenuItem", "RadioButton", "CheckBox")
        case .field: return controls.filter(\.isField)
        }
    }

    /// The one control with this name, or the one whose name has every word said.
    private static func named(_ object: [String], partly: Bool, in controls: [Screen.Control]) -> Screen.Control? {
        let pressable = controls.filter { !isPlayer($0) }
        var found = pressable.filter { words($0.label) == object }
        if found.isEmpty, partly {
            let wanted = object.filter { !filler.contains($0) && !popups.contains($0) }
            // A lone number or letter is in too many names to mean one.
            guard wanted.contains(where: { $0.count > 2 && $0.contains(where: \.isLetter) }) else { return nil }
            found = pressable.filter { has(wanted, words($0.label)) }
        }
        // A picture or a field with the same name stands beside the button that was meant.
        let buttons = found.filter { !$0.isField && $0.role != "Image" }
        if !buttons.isEmpty { found = buttons }
        return clearest(found, in: controls)
    }

    /// The only one. Every comment has a Like of its own, so beside a player the one that says "video" is meant.
    private static func clearest(_ found: [Screen.Control], in controls: [Screen.Control]) -> Screen.Control? {
        if let only = one(found) { return only }
        return controls.contains(where: isPlayer) ? one(found.filter { words($0.label).contains("video") }) : nil
    }

    private static func one(_ controls: [Screen.Control]) -> Screen.Control? {
        let ordered = inOrder(controls)
        return distinct(ordered).count == 1 ? ordered.last : nil
    }

    private static func biggest(_ images: [Screen.Control]) -> Screen.Control? {
        func area(_ control: Screen.Control) -> CGFloat { box(control).width * box(control).height }
        let sorted = images.sorted { area($0) > area($1) }
        guard let first = sorted.first else { return nil }
        return sorted.count == 1 || area(first) >= area(sorted[1]) * 2 ? first : nil
    }

    /// Without the second of two that are one thing: a picture and its title that open the same page, or a row and the button inside it.
    private static func distinct(_ controls: [Screen.Control]) -> [Screen.Control] {
        controls.reduce(into: []) { kept, control in
            if !duplicate(control, in: kept) { kept.append(control) }
        }
    }

    private static func duplicate(_ control: Screen.Control, in previous: [Screen.Control]) -> Bool {
        guard !control.label.isEmpty else { return false }
        return previous.contains { other in
            other.label == control.label && (other.role != control.role || control.role == "Link")
                && box(other).insetBy(dx: -24, dy: -24).intersects(box(control))
        }
    }

    /// Top to bottom and left to right. Things side by side are rarely at the very same height, so they are put in lines first.
    private static func inOrder(_ controls: [Screen.Control]) -> [Screen.Control] {
        var lines: [[Screen.Control]] = []
        for control in controls.sorted(by: { (box($0).minY, $0.row) < (box($1).minY, $1.row) }) {
            if let first = lines.last?.first, abs(box(control).minY - box(first).minY) <= 8 || abs(box(control).midY - box(first).midY) <= 8 {
                lines[lines.count - 1].append(control)
            } else { lines.append([control]) }
        }
        return lines.flatMap { line in line.sorted { (box($0).minX, $0.row) < (box($1).minX, $1.row) } }
    }

    private static func box(_ control: Screen.Control) -> CGRect { control.frame ?? .zero }

    /// A weighty control is pressed only when the request says what it does, in either language.
    private static func mayPress(_ control: Screen.Control, _ request: String, _ said: [String]) -> Bool {
        if !SafetyGate.isRisky(label: control.label) || SafetyGate.asks(request, for: control.label) { return true }
        let weighty = control.label.split { !$0.isLetter }.map(String.init).filter { SafetyGate.isRisky(label: $0) }
        return !weighty.isEmpty && weighty.allSatisfy { word in words(word).allSatisfy { said.contains($0) } }
    }

    // MARK: - What is on the window

    /// The rows of the browser's own bars, which are not the page. A control does not say what it is inside of, so this goes by place:
    /// all that is level with the address or above it, and the row of bookmarks right below, which comes before anything of the page.
    private static func browserBars(_ controls: [Screen.Control], app: String) -> Set<Int> {
        let isAddress: (Screen.Control) -> Bool = { $0.isField && !Set(words($0.label)).isDisjoint(with: ["endereco", "address", "url", "smart", "inteligente"]) }
        guard SafetyGate.isBrowser(app), let address = controls.filter(isAddress).min(by: { box($0).minY < box($1).minY }) else { return [] }
        let edge = box(address).maxY
        let pageStart = controls.filter { $0.row > address.row && !["Button", "PopUpButton", "MenuButton", "RadioButton", "CheckBox"].contains($0.role) }.map(\.row).min() ?? .max
        return Set(controls.filter { box($0).midY < edge || box($0).midY < edge + 40 && $0.row > address.row && $0.row < pageStart }.map(\.row))
    }

    private static func isPlayer(_ control: Screen.Control) -> Bool { control.role == "Group" && isPlayer(control.label) }
    private static func isPlayer(_ name: String) -> Bool { AppIndex.fold(name).range(of: #"video player|player de video"#, options: .regularExpression) != nil }
    private static func hasPlayer(_ screen: Screen) -> Bool { screen.controls.contains(where: isPlayer) || screen.headings.contains(where: isPlayer) }

    private static func videoSite(_ screen: Screen) -> Bool {
        !Set(words(screen.title)).isDisjoint(with: ["youtube", "vimeo"])
    }

    private static let duration = try! NSRegularExpression(
        pattern: #"(?i)(?<!\bh[aá] )\b\d+ (?:hora|hour|minut|segund|second)\w*\b(?! (?:ago|atr[aá]s))"#)
    private static let timestamp = try! NSRegularExpression(
        pattern: #"(?:^|\s)\[?(?:\d{1,3}:[0-5]\d:|\d{1,3}:)[0-5]\d\]?(?=\s|$)"#)

    private static func isVideoMetadata(_ label: String) -> Bool {
        label.range(of: #"(?i)^\s*(?:(?:acessar o canal|p[aá]gina inicial|in[ií]cio do youtube|youtube home|ir para o canal|ver canal|go to channel|view channel|visit channel|ad|sponsored|patrocinado|an[uú]ncio|publicidade)\b|h[aá] \d+ |\d+ (?:views|visualizaç[õo]es)\b)"#, options: .regularExpression) != nil
    }

    /// Spoken durations work across apps. A compact time code is meaningful on a video site only.
    private static func isVideo(_ label: String, onSite: Bool) -> Bool {
        guard !isVideoMetadata(label) else { return false }
        let range = NSRange(label.startIndex..., in: label)
        let pattern: NSRegularExpression
        if duration.firstMatch(in: label, range: range) != nil { pattern = duration }
        else if onSite, timestamp.firstMatch(in: label, range: range) != nil { pattern = timestamp }
        else { return false }
        let title = pattern.stringByReplacingMatches(in: label, range: range, withTemplate: " ")
        return title.split { !$0.isLetter }.contains { $0.count > 2 && !filler.contains($0.lowercased()) }
    }

    // MARK: - Words

    /// The words of a text, with those that mean the same made one. A shortcut at the end, as in "Pause (k)", is not part of a name.
    private static func words(_ text: String) -> [String] {
        AppIndex.fold(text)
            .replacingOccurrences(of: #"\s+\([^\s)]*\)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:fazer login|sign in|log in)\b"#, with: "login", options: .regularExpression)
            .replacingOccurrences(of: #"\bnao gostei\b"#, with: "descurtir", options: .regularExpression)
            .replacingOccurrences(of: #"\bpop[ -]up\b"#, with: "popup", options: .regularExpression)
            .replacingOccurrences(of: #"\be-mail"#, with: "email", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map { meaning[String($0)] ?? String($0) }
    }

    /// A search box often has no name, only the hint written in it.
    private static func name(_ control: Screen.Control) -> [String] {
        words(control.isField && control.label.isEmpty ? control.value : control.label) + (control.role == "SearchField" ? ["pesquisar"] : [])
    }

    private static func has(_ wanted: [String], _ name: [String]) -> Bool {
        wanted.allSatisfy { word in name.contains { same(word, $0) } }
    }

    private static func same(_ said: String, _ word: String) -> Bool {
        if said == word { return true }
        // One or several, but "segundo" is not the "segundos" of a video's length.
        guard said.count > 3, ordinal(said) == nil else { return false }
        return said + "s" == word || word + "s" == said
    }

    private static let last = -1

    private static func ordinal(_ word: String) -> Int? {
        if let known = ordinals[word] { return known }
        let digits = word.prefix { $0.isASCII && $0.isNumber }
        guard ["", "º", "ª", "o", "a", "st", "nd", "rd", "th"].contains(String(word.dropFirst(digits.count))) else { return nil }
        return Int(digits).flatMap { $0 > 0 ? $0 : nil }
    }

    private static let ordinals: [String: Int] = {
        var all = ["ultimo": last, "ultima": last, "last": last]
        for (index, stem) in ["primeir", "segund", "terceir", "quart", "quint", "sext", "setim", "oitav", "non", "decim"].enumerated() {
            all[stem + "o"] = index + 1
            all[stem + "a"] = index + 1
        }
        for (index, word) in ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"].enumerated() { all[word] = index + 1 }
        return all
    }()

    private static let verbs: Set<String> = [
        "clica", "clique", "clicar", "clicando", "clico", "abre", "abra", "abrir", "abrindo", "toca", "toque", "tocar", "tocando", "aperta", "aperte", "apertar", "apertando",
        "pressiona", "pressione", "pressionar", "seleciona", "selecione", "selecionar", "selecionando", "escolhe", "escolha", "escolher", "vai", "va", "ir", "vamos", "indo",
        "entra", "entre", "entrar", "click", "clicking", "open", "opening", "tap", "touch", "press", "hit", "select", "choose", "pick", "go",
    ]

    /// Only singular: "abre 3 links" is not the third, and "vídeos" is the name of a tab.
    private static let nouns: [String: Kind] = [
        "video": .video, "resultado": .result, "result": .result, "link": .link, "foto": .image, "imagem": .image, "photo": .image, "image": .image, "picture": .image,
        "botao": .button, "button": .button, "aba": .tab, "guia": .tab, "tab": .tab, "item": .item, "mensagem": .message, "message": .message, "opcao": .option, "option": .option,
        "barra": .field, "campo": .field, "caixa": .field, "bar": .field, "field": .field, "box": .field,
    ]

    /// What has one meaning in both languages, by the word used here for it.
    private static let synonyms: [String: [String]] = [
        "pesquisar": ["pesquisa", "pesquise", "buscar", "busca", "busque", "search"],
        "proximo": ["proxima", "next", "seguinte"],
        "voltar": ["volta", "volte", "back"],
        "fechar": ["fecha", "feche", "close", "dismiss", "dispensar"],
        "play": ["reproduzir", "reproduza"],
        "curtir": ["curte", "gostei", "like"],
        "inscrever": ["inscreva", "subscribe"],
        "enviar": ["envia", "envie", "mandar", "send"],
        "configuracoes": ["configuracao", "ajustes", "settings"],
        "entrar": ["login"],
        "baixar": ["baixa", "baixe", "download"],
        "compartilhar": ["compartilha", "compartilhe", "share"],
    ]
    private static let meaning: [String: String] = synonyms.reduce(into: [:]) { all, group in for word in group.value { all[word] = group.key } }

    private static let filler: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "de", "do", "da", "dos", "das", "em", "no", "na", "nos", "nas", "para", "pra", "pro", "por", "com", "ao", "aos", "e", "se", "ai", "la", "ali", "aqui",
        "esse", "essa", "este", "esta", "isso", "isto", "aquele", "aquela", "nesse", "nessa", "neste", "nesta", "nisso", "naquele", "naquela", "desse", "dessa", "deste", "desta",
        "ele", "ela", "nele", "nela", "meu", "minha", "numero", "the", "an", "to", "on", "in", "of", "at", "for", "and", "my", "this", "that", "it", "here", "there", "number",
    ]
    private static let popups: Set<String> = ["janelinha", "caixinha", "popup", "aviso", "banner", "modal", "dialogo", "dialog"]
    /// Where the thing is, which says nothing of which one it is: "o primeiro item da lista".
    private static let surroundings: Set<String> = ["cima", "lista", "pagina", "tela", "janela", "list", "page", "screen", "window"]
    private static let browserWords: Set<String> = [
        "aba", "guia", "tab", "favorito", "favoritos", "bookmark", "bookmarks", "extensao", "extensoes", "extension", "extensions", "endereco", "address", "navegador", "browser",
    ]
}
