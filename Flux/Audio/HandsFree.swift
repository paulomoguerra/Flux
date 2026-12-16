import Foundation

/// Finds where one spoken request starts and ends, so hands-free conversation needs no key.
/// It reads the voice detector's chance of speech for each 32 ms chunk; a pause marks the end.
struct Endpointer {
    static let chunk = 512                       // 32 ms at 16 kHz, what the voice detector reads at a time
    static let shortest = 0.25                   // seconds of voice; anything shorter is a cough or a click
    static let endAfter = 1.0                    // seconds of quiet that end a request when the turn detector has not already
    static let preRoll = 0.8                     // seconds kept from before the voice was noticed: a weak start is noticed late
    static let longest = 29.0                    // with the pre-roll, a request stays inside the 30 s Whisper reads at once

    private(set) var inSpeech = false
    private var position = 0
    private var quietRun = 0
    private var voiceStart = 0

    /// Seconds of quiet since the voice last stopped, while a request is under way.
    var quietSeconds: Double { inSpeech ? Double(quietRun) / Recorder.sampleRate : 0 }

    /// The request heard so far, ended early because the turn detector judged it complete.
    mutating func finish() -> Range<Int>? {
        guard inSpeech else { return nil }
        inSpeech = false
        guard Double(position - quietRun - voiceStart) / Recorder.sampleRate >= Self.shortest else { return nil }
        return max(0, voiceStart - Int(Self.preRoll * Recorder.sampleRate)) ..< position
    }

    /// Feeds the chances for newly heard chunks. Returns the sample range of a finished request, once.
    mutating func feed(_ chances: [Float]) -> Range<Int>? {
        var found: Range<Int>?
        for chance in chances {
            position += Self.chunk
            if let range = step(chance), found == nil { found = range }
        }
        return found
    }

    private mutating func step(_ chance: Float) -> Range<Int>? {
        let rate = Recorder.sampleRate
        if !inSpeech {
            // Bars below the usual 0.5 and 0.35: a laptop microphone set low gives a voice across the room about 0.5.
            if chance >= 0.4 {
                inSpeech = true
                quietRun = 0
                voiceStart = position - Self.chunk
            }
            return nil
        }
        // A lower bar to stay in speech than to enter it, so soft word endings do not cut the sentence.
        quietRun = chance >= 0.25 ? 0 : quietRun + Self.chunk
        let ended = Double(quietRun) / rate >= Self.endAfter
        let tooLong = Double(position - voiceStart) / rate >= Self.longest
        guard ended || tooLong else { return nil }
        inSpeech = false
        guard Double(position - quietRun - voiceStart) / rate >= Self.shortest else { return nil }
        return max(0, voiceStart - Int(Self.preRoll * rate)) ..< position
    }
}

enum HandsFree {
    private static let goodbyes = [
        "tchau", "ate mais", "ate logo", "encerrar a conversa", "encerra a conversa", "encerrar conversa",
        "fim da conversa", "para de ouvir", "pare de ouvir",
        "bye", "goodbye", "thats all", "stop listening", "end the conversation", "end conversation",
    ]

    /// How recognizers sometimes write "tchau". Only on their own: "limpa o chão" must not end anything.
    private static let misheardGoodbyes: Set<String> = ["chao", "chau", "xau", "ciao", "tchao"]

    /// Words around a goodbye that do not change it: "Ok, obrigado, tchau Flux" is still a goodbye.
    private static let filler: Set<String> = [
        "flux", "ok", "okay", "obrigado", "obrigada", "valeu", "entao", "e", "isso", "por", "hoje", "bom",
        "thanks", "thank", "you", "then", "well",
    ]

    enum Ending { case complete, dangling, unclear }

    private static let dangling: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "de", "do", "da", "dos", "das", "em", "no", "na", "nos", "nas", "para", "pra", "pro", "por", "com", "e", "ou", "que", "se",
        "mas", "meu", "minha", "ao", "pelo", "pela", "sobre", "ate", "quando", "porque", "abre", "abra", "clica", "clique", "escreve", "digita", "procura", "pesquisa", "coloca",
        "the", "an", "of", "in", "on", "to", "for", "with", "and", "or", "my", "open", "click", "type", "search",
    ]

    /// Whether the words so far can stand as a request. A known command ends at the first short pause; "abre o…" waits for the rest.
    static func ending(of text: String) -> Ending {
        let said = QuickCommand.normal(text)
        guard let last = said.split(separator: " ").last else { return .unclear }
        // "Para" is also a word that joins others, but on its own it has to stop things at once.
        if isStop(text) { return .complete }
        if dangling.contains(String(last)) || text.hasSuffix(",") { return .dangling }
        let reading = QuickCommand.read(text) { AppIndex.shared.bundleID(for: $0) }
        if reading.rest.isEmpty, !reading.commands.isEmpty { return .complete }
        if QuickAnswer.reply(to: text, language: .pt) != nil || isGoodbye(text) || isStop(text) { return .complete }
        return .unclear
    }

    /// The recognizer can join an acknowledgment and a scroll order as "vou lá para cima".
    /// The direction alone never authorizes an action. Re-listen to the part after the pause.
    static func uncertainScroll(_ text: String) -> QuickCommand? {
        let words = QuickCommand.normal(QuickCommand.withoutLeadIn(text))
        switch words {
        case "vou la para cima", "vou la pra cima": return .scroll(.up, .normal)
        case "vou la para baixo", "vou la pra baixo": return .scroll(.down, .normal)
        default: return nil
        }
    }

    /// Said on their own, these stop whatever Flux is doing.
    static func isStop(_ text: String) -> Bool {
        ["para", "pare", "parar", "para tudo", "para com isso", "cancela", "cancelar", "chega", "deixa", "deixa pra la", "esquece", "stop", "cancel", "never mind"]
            .contains(QuickCommand.normal(text))
    }

    /// "Flux" is not a Portuguese word, so recognizers write what it sounds like: Flups, Fluts, Flips, Flaks… At the start of a
    /// sentence, a short word of that shape is the name. Ordinary words ("flor", "fluxo", "plus") do not have it.
    private static let soundsLikeName = #"^fl[aeiou]{1,2}(?:x|[ckpt]{1,2}s|s)$"#

    /// Puts the name right when the sentence opens with something that sounds like it: "Flups, abre…" → "Flux, abre…".
    static func restoringName(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = trimmed.prefix { $0.isLetter }
        let rest = trimmed.dropFirst(first.count)
        guard first.lowercased().range(of: soundsLikeName, options: .regularExpression) != nil, !rest.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)).isEmpty else { return trimmed }
        let words = String(rest.drop { !$0.isLetter && !$0.isNumber })
        // It also has to be used like a name: a pause after it, or an order or a question right behind.
        let paused = rest.first.map { ",.:;!".contains($0) } ?? false
        guard first.lowercased() == "flux" || paused || SystemBrain.obviousRoute(words) != nil else { return trimmed }
        return "Flux, " + words
    }

    static func namesFlux(_ text: String) -> Bool {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).contains("flux")
    }

    /// A goodbye ends the conversation; a sentence that only mentions one ("manda tchau pra Ana") does not.
    /// A short sentence that starts or ends with one counts too, because a name is often misheard ("Tchau, filho").
    static func isGoodbye(_ text: String) -> Bool {
        let words = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "'", with: "")
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty && !filler.contains($0) }
        let said = words.joined(separator: " ")
        if goodbyes.contains(said) || misheardGoodbyes.contains(said) { return true }
        // "Escreve tchau" and "clica em tchau" are orders.
        if let first = words.first, Agent.isOrderVerb(first) { return false }
        return words.count <= 3 && goodbyes.contains { said.hasPrefix($0 + " ") || said.hasSuffix(" " + $0) }
    }
}
