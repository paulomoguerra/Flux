import Foundation

/// A WhatsApp recording control and a received voice note both contain "Mensagem de voz".
/// Only a pressable message in the history can be a playback target.
struct VoiceNote: Equatable {
    struct Request: Equatable {
        var sender: String?
        var own = false
        var seconds: Int?
        var first = false
    }

    let row: Int
    let label: String
    let own: Bool
    let seconds: Int
    let y: Double

    static func isRecorder(id: String, label: String) -> Bool {
        if id == "ChatBar_VoiceMessageButton" { return true }
        let text = QuickCommand.normal(label)
        return ["mensagem de voz", "voice message", "gravar audio", "gravar mensagem de voz", "record voice message", "record audio", "microphone", "microfone"].contains(text)
    }

    static func asksToRecord(_ text: String) -> Bool {
        guard !text.contains("?") else { return false }
        return QuickCommand.normal(text).wholeMatch(of: /(?:(?:comeca a |comece a )?grav(?:a|e|ar) (?:um |uma |o |a )?(?:audio|mensagem de voz)(?: no whatsapp)?|(?:start )?record(?:ing)? (?:a |an )?(?:voice message|audio))/) != nil
    }

    static func request(_ text: String, inWhatsApp: Bool) -> Request? {
        let s = QuickCommand.normal(text)
        guard inWhatsApp || s.contains(/\b(?:whats ?app|zapzap|zap)\b/),
              !s.contains(/\b(?:video|musica|spotify|youtube|podcast|nao|nunca|never|dont|do not)\b/),
              s.contains(/^(?:e )?(?:(?:da|dar|aperta|apertar|aperte|clica|clicar|clique|pressiona|pressione|press|click)(?: no| em| o| on)? )?(?:play|reproduz|reproduza|reproduzir|toca|toque|tocar|escuta|escutar|ouve|ouvir|ouca|quero ouvir|listen to)\b/),
              s.contains(/\b(?:audio|audios|mensagem de voz|voice (?:message|note))\b/) || s.hasSuffix("play") || s.hasSuffix("play no whatsapp")
        else { return nil }
        let own = s.contains(/\b(?:meu|minha|que eu (?:enviei|mandei)|my|i sent)\b/)
        var sender: String?
        if let name = s.firstMatch(of: /\b(?:audio|mensagem de voz|voice (?:message|note)) (?:do|da|de|from) (.+?)(?: no whats ?app| no zap| de \d+ segundos?| que (?:ele|ela|me)|$)/)?.1,
           !["whatsapp","whats app","zap","voz","hoje","ontem","agora","meu contato"].contains(String(name)),
           !name.contains(/^\d/) { sender = String(name) }
        return Request(sender: sender, own: own, seconds: duration(s), first: s.contains(/\b(?:primeiro|primeira|first|mais antigo)\b/))
    }

    private static func duration(_ text: String) -> Int? {
        let minutes = text.firstMatch(of: /\b(\d{1,3})\s*(?:minutos?|minutes?|min|m)\b/).flatMap { Int($0.1) } ?? 0
        let seconds = text.firstMatch(of: /\b(\d{1,3})\s*(?:segundos?|seconds?|seg|s)\b/).flatMap { Int($0.1) } ?? 0
        if minutes + seconds > 0 { return minutes * 60 + seconds }
        if let clock = text.firstMatch(of: /(?:duracao|duration)\s*:?\s*(\d{1,3}):([0-5]\d)\b/),
           let m = Int(clock.1), let s = Int(clock.2) { return m * 60 + s }
        return nil
    }

    static func select(_ request: Request, in notes: [Self]) -> Self? {
        let matching = notes.filter { $0.own == request.own && (request.seconds == nil || $0.seconds == request.seconds) }
        guard let selected = (request.first ? matching.min { $0.y < $1.y } : matching.max { $0.y < $1.y }),
              matching.filter({ $0.y == selected.y }).count == 1 else { return nil }
        return selected
    }

    static func read(_ elements: [[String: Any]]) -> [Self] {
        func index(_ element: [String: Any]) -> Int? { (element["element_index"] as? NSNumber)?.intValue }
        func bounds(_ element: [String: Any]) -> CGRect? {
            guard let f = element["frame"] as? [String: Any], let x = f["x"] as? NSNumber, let y = f["y"] as? NSNumber,
                  let w = (f["w"] ?? f["width"]) as? NSNumber, let h = (f["h"] ?? f["height"]) as? NSNumber else { return nil }
            return CGRect(x: x.doubleValue, y: y.doubleValue, width: w.doubleValue, height: h.doubleValue)
        }
        let groups = elements.filter { $0["automation_id"] as? String == "ChatMessagesTableView" }
        guard groups.count == 1, let group = groups.first, let root = index(group), let pane = bounds(group),
              !elements.contains(where: { ["AXMenu","AXSheet","AXDialog"].contains($0["role"] as? String ?? "") }) else { return [] }
        var result: [Self] = []
        for element in elements {
            guard element["automation_id"] as? String == "WAMessageBubbleTableViewCell",
                  (element["parent_index"] as? NSNumber)?.intValue == root,
                  ["AXStaticText","AXButton"].contains(element["role"] as? String ?? ""),
                  (element["actions"] as? [String])?.contains("AXPress") == true, element["enabled"] as? Bool != false,
                  let row = index(element), let box = bounds(element), box.height > 8, box.width > 8,
                  pane.contains(CGPoint(x: box.midX, y: box.midY)) else { continue }
            let raw = TreeParser.visible((element["description"] ?? element["label"] ?? element["title"]) as? String ?? "")
            let label = AppIndex.fold(raw)
            guard label.contains(/^(?:sua |your )?(?:mensagem de voz|voice message),?\s+(?:duracao|duration)\s*:/),
                  let seconds = duration(label) else { continue }
            result.append(Self(row: row, label: raw, own: label.hasPrefix("sua ") || label.hasPrefix("your "), seconds: seconds, y: box.midY))
        }
        return result
    }

    static func pauseControl(_ control: Screen.Control) -> Bool {
        control.isEnabled && !control.isNamedInside && ["Button","MenuButton"].contains(control.role)
            && ["pausar", "pause", "pause voice message", "pausar mensagem de voz", "pausar audio"].contains(QuickCommand.normal(control.label))
    }

    func confirmed(by screen: Screen) -> Bool {
        if screen.controls.contains(where: Self.pauseControl) { return true }
        let previous = QuickCommand.normal(label)
        return screen.voiceNotes.contains { note in
            guard note.own == own, note.seconds == seconds else { return false }
            let heard = QuickCommand.normal(note.label)
            return [("nao ouvida","ouvida"),("unplayed","played")].contains { before, after in
                previous.hasSuffix(" " + before) && heard == previous.dropLast(before.count) + after
            }
        }
    }
}
