import Foundation
import NaturalLanguage

/// Cuts a stream of model text into sentences, so speech can start before the reply is finished.
struct SentenceChunker {
    private var buffer = ""
    private var emitted = 0

    mutating func feed(_ text: String) -> [String] {
        buffer += text
        var sentences: [String] = []
        while let cut = boundary() {
            let sentence = String(buffer[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[cut...])
            if !sentence.isEmpty {
                sentences.append(sentence)
                emitted += 1
            }
        }
        return sentences
    }

    mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private static let abbreviations: Set<String> = ["sr", "sra", "dr", "dra", "mr", "mrs", "ms", "prof", "vs", "av"]

    /// True when the period at `index` closes a single letter ("e.g.") or a title ("Dr."), not a sentence.
    private func endsWithAbbreviation(upTo index: String.Index) -> Bool {
        var start = index
        while start > buffer.startIndex, buffer[buffer.index(before: start)].isLetter {
            start = buffer.index(before: start)
        }
        let word = buffer[start..<index].lowercased()
        return word.count <= 1 || Self.abbreviations.contains(word)
    }

    /// A sentence ends at . ! ? … or a newline, followed by whitespace. "3.14" and "e.g. x" stay whole.
    /// The very first piece of a reply may also end at a comma, so the voice starts while the rest is still being written.
    private func boundary() -> String.Index? {
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let ch = buffer[index]
            let next = buffer.index(after: index)
            if ch == "\n" { return next }
            if next < buffer.endIndex, buffer[next].isWhitespace {
                let length = buffer.distance(from: buffer.startIndex, to: next)
                if "!?…".contains(ch) { return next }
                if ch == ".", length >= 12, !endsWithAbbreviation(upTo: index) { return next }
                if ch == ",", emitted == 0, length >= 10 { return next }
            }
            index = next
        }
        return nil
    }
}

enum Speechify {
    /// Removes what a voice should not read: markdown marks, emoji, URLs' protocol noise.
    static func clean(_ text: String) -> String {
        var out = text
        out = out.replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: #"https?://(www\.)?"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"[*_`#>|~]"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"^\s*[-•]\s+"#, with: "", options: .regularExpression)
        out = String(out.unicodeScalars.filter { !$0.properties.isEmojiPresentation })
        return out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let portugueseWords: Set<String> = [
        "o", "os", "um", "uma", "de", "da", "dos", "das", "na", "nos", "nas", "em", "para", "pra", "por",
        "que", "qual", "quais", "como", "onde", "quando", "quem", "quanto", "e", "ou", "mas", "com", "sem", "se", "eu", "voce",
        "meu", "minha", "seu", "sua", "isso", "esse", "essa", "este", "esta", "aqui", "ali", "agora", "hoje", "amanha", "ontem",
        "sim", "nao", "pode", "favor", "obrigado", "obrigada", "ola", "oi", "tchau", "pronto", "certo", "claro", "abre", "abra",
        "abrir", "abri", "fecha", "feche", "fechar", "fechei", "clica", "clique", "aperta", "aperte", "apertei", "digita", "digite",
        "escreve", "escreva", "pesquisa", "pesquise", "procura", "procure", "mostra", "mostre", "diz", "diga", "fala", "fale",
        "faz", "faca", "cria", "crie", "cancela", "cancelar", "confirma", "para", "pare", "esta", "estao", "sao", "foi", "tem",
        "tenho", "quero", "preciso", "posso", "horas", "tela", "janela", "arquivo", "pasta", "calculadora", "navegador", "novo",
        "nova", "tudo", "nada", "muito", "tambem", "ja", "ainda", "depois", "antes", "resultado", "botao", "aplicativo",
    ]
    private static let englishWords: Set<String> = [
        "the", "an", "of", "to", "in", "on", "at", "for", "with", "from", "and", "or", "but", "is", "are", "was", "were", "be",
        "it", "this", "that", "these", "those", "what", "which", "how", "where", "when", "who", "why", "i", "you", "my", "your",
        "we", "yes", "not", "please", "thanks", "thank", "hello", "hi", "hey", "bye", "done", "sure", "okay", "open",
        "opened", "close", "closed", "click", "press", "pressed", "type", "typed", "write", "search", "find", "show", "tell", "say",
        "make", "create", "cancel", "stop", "go", "can", "could", "would", "should", "want", "need", "have", "has", "time",
        "screen", "window", "file", "folder", "calculator", "browser", "new", "all", "nothing", "now", "today", "tomorrow", "result",
        "button", "app", "there", "here", "right", "looks", "like", "currently",
    ]

    /// For someone who mixes the two: one plain Portuguese word is enough, since English sentences have none.
    static func mixedLanguage(of text: String, fallback: Lang) -> Lang {
        let words = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(whereSeparator: { !$0.isLetter }).map(String.init)
        let shared: Set<String> = ["a", "as", "do", "no", "me", "e", "o"]
        if words.contains(where: { portugueseWords.contains($0) && !englishWords.contains($0) && !shared.contains($0) }) { return .pt }
        return language(of: text, fallback: fallback)
    }

    /// Short phrases defeat statistical language detection, so common words vote first.
    static func language(of text: String, fallback: Lang) -> Lang {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let words = folded.split(whereSeparator: { !$0.isLetter }).map(String.init)
        var pt = Double(words.filter(portugueseWords.contains).count)
        var en = Double(words.filter(englishWords.contains).count)
        if text.unicodeScalars.contains(where: { "ãõçáéíóúâêôàÃÕÇÁÉÍÓÚÂÊÔÀ".unicodeScalars.contains($0) }) { pt += 2 }
        if pt != en { return pt > en ? .pt : .en }

        guard text.count >= 24 else { return fallback }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.portuguese, .english]
        recognizer.processString(text)
        let scores = recognizer.languageHypotheses(withMaximum: 2)
        pt = scores[.portuguese] ?? 0
        en = scores[.english] ?? 0
        if abs(pt - en) < 0.3 { return fallback }
        return pt > en ? .pt : .en
    }
}
