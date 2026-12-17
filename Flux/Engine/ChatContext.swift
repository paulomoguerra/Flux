import Foundation

/// Context is local and short-lived. A saved history item cannot supply a live target or consent.
/// A change of window, chat or text always invalidates a pending edit.
struct ChatContext {
    struct Anchor: Equatable {
        let window: Toolbox.Target
        let title: String
        let field: String
        let date: Date
        var documentID: Int? = nil
        func matches(_ now: Anchor) -> Bool {
            window == now.window && documentID == now.documentID && title == now.title && field == now.field &&
            (0..<180).contains(now.date.timeIntervalSince(date))
        }
    }

    struct Draft {
        let anchor: Anchor
        let text: String
    }

    var waitingForText: Anchor?
    var draft: Draft?
    /// Sent in T3 Code and not seen leaving, so it is not sent again.
    var unconfirmed: Draft?
    var opened: Anchor?
    var playback: (text: String, date: Date)?

    /// A draft in an assistant's editor is still on the screen after the session is closed, so "envia" in the next one may
    /// submit it. The same window, field, text and three minutes are checked then. Messages to people are forgotten.
    mutating func endSession() {
        self = ChatContext(draft: draft.flatMap { Self.assistantBundle($0.anchor.window.bundleID) ? $0 : nil })
    }

    enum Edit: Equatable {
        case remove(String), replace(String, String), lastWord
        /// "Não, escreve pra ela às 11": the whole draft Flux wrote gives way to this one.
        case rewrite(String)
        /// "Troca 10 por 12 por 1" can be split in more than one place. Only a draft that fits a single reading is changed.
        case oneOf([Edit])

        /// A bare "não" needs its pause: "não troca Ana por Bia" is a refusal, "não, troca Ana por Bia" a correction.
        private static let lead = #"(?i)^\W*(?:flux\W+)?(?:(?:(?:não|nao|no|opa|errado|espera|pera)(?:\s*[,.!;:…]+|(?=\s+(?:na verdade|aliás|alias|quer dizer|ou melhor)\b))|(?:na verdade|aliás|alias|quer dizer|ou melhor|actually)\b\s*[,.!;:…]*)\s*)+"#

        /// What is ordered after "não," or "na verdade", or nil when the sentence does not open as a correction.
        static func corrected(_ text: String) -> String? {
            guard let opening = text.range(of: lead, options: .regularExpression), opening.upperBound < text.endIndex else { return nil }
            return String(text[opening.upperBound...])
        }

        static func read(_ text: String) -> Self? {
            let correction = corrected(text)
            // "Muda o volume para 30" remains a Mac control, even with a draft open.
            if QuickCommand.normal(correction ?? text).contains(/^(?:muda|mude|troca|troque|change) (?:o |a |the )?(?:volume|som|brilho|brightness|aba|guia|tab)\b/) { return nil }
            if let correction, let body = rewriting(correction) { return .rewrite(body) }
            guard !text.contains("?") else { return nil }
            // "… e envia", "por favor" and "na mensagem" speak to Flux; none of them is part of the new words.
            var phrase = Dictated.withoutSending(correction ?? text).text
            for tail in [#"(?i)(?<!\s(?:por|para|pra|with))[,\s]+(?:por favor|please)[\s.!]*$"#,
                         #"(?i)\s+(?:(?:n[ao]|d[ao]|nesse|nessa|desse|dessa)\s+(?:mensagem|rascunho)|in the (?:message|draft))[\s.!]*$"#] {
                phrase = phrase.replacingOccurrences(of: tail, with: "", options: .regularExpression)
            }
            phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).subtracting(.init(charactersIn: "\"“”")))
            let normal = QuickCommand.normal(phrase)
            if normal.wholeMatch(of: /(?:apaga|apague|tira|remove|remova|exclui) (?:a )?ultima palavra|(?:remove|delete) (?:the )?last word/) != nil { return .lastWord }
            if let m = phrase.wholeMatch(of: /(?i)(?:agora )?(troca|troque|substitui|substitua|replace|muda|mude|corrige|corrija|change) (?:a palavra |o trecho )?(.+)/) {
                // "Troca levo pra escola por busco em casa": the "pra" belongs to the words when there is a "por".
                let swap = #"\s+(por|pel[oa]s?|with)\s+"#, turn = #"\s+(para|pr[ao]s?|to)\s+"#
                let swaps = ["troca", "troque", "substitui", "substitua", "replace"].contains(m.1.lowercased())
                let words = String(m.2)
                return split(words, at: swaps ? swap : turn) ?? split(words, at: swaps ? turn : swap)
            }
            if let m = phrase.wholeMatch(of: /(?i)(?:agora )?(?:coloca|coloque|bota|bote|p[oõ]e|ponha|usa|use|put) (?:a palavra |o trecho )?(.+)/),
               let edit = split(String(m.1), at: #"\s+(?:(?:no lugar|em vez|ao inv[eé]s)\s+(d[eoa]s?)|instead\s+(of))\s+"#, newFirst: true) { return edit }
            if let m = phrase.wholeMatch(of: /(?i)(?:agora )?(?:no lugar|em vez|ao inv[eé]s|instead) (d[eoa]s?|of) (.+?)[,\s]+(?:coloca|coloque|bota|bote|p[oõ]e|ponha|usa|use|put) (.+)/) {
                return swapping(String(m.2), article(in: String(m.1)), String(m.3), nil)
            }
            if let m = phrase.wholeMatch(of: /(?i)(?:agora )?(?:apaga|apague|tira|tire|remove|remova|exclui|delete) (?:a palavra |o trecho |o |a |the word )?["“]?(.+?)["”]?/) {
                return .remove(String(m.1))
            }
            return nil
        }

        /// The same order to write given again, for the open conversation. Another person's name is a new message, not a correction.
        private static func rewriting(_ order: String) -> String? {
            guard QuickCommand.normal(order).contains(/^(?:escreve|escreva|digita|digite|write|type)\b/) else { return nil }
            if let dictated = Dictated.read(order) { return dictated.to == nil ? dictated.text : nil }
            return ChatContext.literal(order)
        }

        private static func split(_ words: String, at separator: String, newFirst: Bool = false) -> Self? {
            guard let regex = try? NSRegularExpression(pattern: separator, options: .caseInsensitive) else { return nil }
            let found = regex.matches(in: words, range: NSRange(words.startIndex..., in: words)).compactMap { hit -> Edit? in
                guard let gap = Range(hit.range, in: words) else { return nil }
                let joint = (1..<hit.numberOfRanges).compactMap { Range(hit.range(at: $0), in: words) }.first.map { String(words[$0]) } ?? ""
                let left = String(words[..<gap.lowerBound]), right = String(words[gap.upperBound...])
                return newFirst ? swapping(right, article(in: joint), left, nil) : swapping(left, nil, right, article(in: joint))
            }
            return found.count > 1 ? .oneOf(found) : found.first
        }

        /// The article inside "pelo", "pro" and "no lugar da". "Pra" is most often just "para".
        private static func article(in joint: String) -> String? {
            let joint = joint.lowercased()
            return joint == "pra" ? nil : joint.wholeMatch(of: /(?:pel|d|pr)(o|a|os|as)/).map { String($0.1) }
        }

        private static func leadingArticle(_ words: String) -> (article: String, rest: String)? {
            words.wholeMatch(of: /(?i)(o|a|os|as)\s+(.+)/).map { (String($0.1), String($0.2)) }
        }

        /// Keeps both articles when both were said, so "troca o Pedro pela Ana" leaves "a Ana" and not "o Ana".
        private static func swapping(_ old: String, _ oldJoint: String?, _ new: String, _ newJoint: String?) -> Self? {
            func bare(_ words: String) -> String { words.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"“”"))) }
            let old = old.trimmingCharacters(in: .whitespaces), new = new.trimmingCharacters(in: .whitespaces)
            let from = oldJoint.map { (article: $0, rest: old) } ?? leadingArticle(old)
            let to = newJoint.map { (article: $0, rest: new) } ?? leadingArticle(new)
            let edit: (String, String)
            if let from, let to { edit = (from.article + " " + bare(from.rest), to.article + " " + bare(to.rest)) }
            else { edit = (bare(from?.rest ?? old), newJoint == nil ? bare(new) : bare(to?.rest ?? new)) }
            return edit.0.isEmpty || edit.1.isEmpty ? nil : .replace(edit.0, edit.1)
        }

        private static func hits(of pattern: String, in text: String) -> [Range<String.Index>] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
        }

        private static func hits(ofWords words: String, in text: String) -> [Range<String.Index>] {
            hits(of: #"(?<![\p{L}\p{M}\p{N}])"# + NSRegularExpression.escapedPattern(for: words) + #"(?![\p{L}\p{M}\p{N}])"#, in: text)
        }

        /// Literal, whole-word matches only. Ambiguous edits do not touch the field.
        func applying(to original: String) -> String? {
            let found: [Range<String.Index>]
            var replacement = ""
            switch self {
            case .rewrite(let text):
                return text == original || text.contains(where: \.isNewline) ? nil : text
            case .oneOf(let readings):
                let results = Set(readings.compactMap { $0.applying(to: original) })
                return results.count == 1 ? results.first : nil
            case .remove(let word): found = Self.hits(ofWords: word, in: original)
            case .lastWord: found = Self.hits(of: #"[\p{L}\p{M}\p{N}]+(?=[.!?…]*$)"#, in: original)
            case .replace(let word, let new):
                let whole = Self.hits(ofWords: word, in: original)
                let from = Self.leadingArticle(word), to = Self.leadingArticle(new)
                if whole.isEmpty, let from, let to {
                    // "Troca o 10 pelo 11" in "às 10": the articles were only how it was said.
                    (found, replacement) = (Self.hits(ofWords: from.rest, in: original), to.rest)
                } else if from == nil, to != nil, whole.count == 1,
                          let before = original[..<whole[0].lowerBound].range(of: #"(?i)(?<![\p{L}\p{M}\p{N}])(?:o|a|os|as)\s+$"#, options: .regularExpression) {
                    (found, replacement) = ([before.lowerBound..<whole[0].upperBound], new)
                } else { (found, replacement) = (whole, new) }
            }
            guard found.count == 1, let range = found.first else { return nil }
            var left = String(original[..<range.lowerBound])
            var right = String(original[range.upperBound...])
            if replacement.isEmpty {
                if left.last == " ", right.isEmpty || right.first == " " || right.first?.isPunctuation == true { left.removeLast() }
                if left.isEmpty { right = String(right.drop { " ,;".contains($0) }) }
            }
            let edited = left + replacement + right
            guard edited != original, edited.contains(where: { $0.isLetter || $0.isNumber }), !edited.contains(where: \.isNewline) else { return nil }
            return edited
        }
    }

    /// Whether what was said could be about a text that is already written.
    static func mayBeCorrection(_ text: String) -> Bool {
        AppIndex.fold(text).contains(/\b(?:nao e|errad[ao]s?|certo|corret[ao]s?|corri(?:ge|ja|gir|gida?)|palavras?|letras?|troca|troque|trocar|muda|mude|mudar|apaga|apague|apagar|tira|tire|tirar|substitu\w+|no lugar|em vez|ao inves|escrev\w+|texto|mensagem|rascunho|frase|encurta|resum\w+|mais curt[ao]|com [a-z](?:\W+[a-z])+|wrong|fix|correct|word|instead|replace|change|spell\w*|shorter|draft)\b/)
    }

    static func startsDictation(_ text: String) -> Bool {
        QuickCommand.normal(text).wholeMatch(of: /(?:(?:nesse chat|neste chat|nessa conversa|nesta conversa|nesse grupo|aqui) )?(?:escreve|escreva|digita|digite|write|type) (?:assim|o seguinte|isso aqui|this|the following)/) != nil
    }

    static func literal(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = trimmed.wholeMatch(of: /(?i)(?:(?:nesse chat|neste chat|nessa conversa|nesta conversa|nesse grupo|aqui)[,:\s]+)?(?:escreve|escreva|digita|digite|write|type)[,:\s]+(?:(?:assim|o seguinte|the following)[,:\s]+)?(.+)/) else { return nil }
        let body = String(m.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        guard !body.isEmpty, !startsDictation(text),
              !QuickCommand.normal(body).contains(/^(?:pra|para|pro|ao|to|uma mensagem|mensagem|a mensagem|uma resposta|um texto|um email|no |na |em |aqui|nesse |nessa |um resumo|um codigo)\b/),
              !QuickCommand.normal(body).contains(/\b(?:no campo|na barra|no titulo|no terminal|no whatsapp|e (?:manda|envia|clica|aperta))\b/) else { return nil }
        return body.prefix(1).uppercased() + body.dropFirst()
    }

    static func question(_ text: String) -> Dictated? {
        let order = Dictated.withoutSending(Dictated.app(in: text)?.rest ?? text)
        let clause = order.text
        let body: Substring, name: String?
        if let match = clause.wholeMatch(of: /(?i)(?:escreve|escreva|digita|digite|redige|redija|prepara|prepare)(?: (?:uma |a )?(?:mensagem|resposta))?(?: (?:pra|para|pro|ao|à) (?:o |a )?([\p{L} .'-]{2,50}?))?[,:\s]+perguntando[,:\s]+(.+)/) {
            body = match.2
            name = match.1.map(String.init)
        } else if let match = clause.wholeMatch(of: /(?i)(?:(?:na conversa com|no chat com) (?:o |a )?([\p{L} .'-]{2,50}?)[,:\s]+)?(?:pergunta|pergunte)[,:\s]+((?:que horas|quando|onde|como|qual|quanto|quem|por que|se) .+)/) {
            guard match.1 != nil else { return nil }
            name = match.1.map(String.init)
            body = match.2
        } else { return nil }
        var words = String(body).trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".?!\"“”")))
        guard !words.isEmpty else { return nil }
        if words.lowercased().hasPrefix("se ") { words = String(words.dropFirst(3)) }
        guard !words.isEmpty else { return nil }
        let recipient = name.flatMap { ["ele","ela","eles","elas"].contains(AppIndex.fold($0)) ? nil : $0 }
        return Dictated(to: recipient, text: words.prefix(1).uppercased() + words.dropFirst() + "?", sends: order.sends)
    }

    static func assistantBundle(_ bundle: String?) -> Bool {
        #if DEBUG
        if bundle == "io.github.paulomoguerra.fluxgym", ProcessInfo.processInfo.environment["FLUX_ONLY_APP"] == bundle,
           ProcessInfo.processInfo.environment["FLUX_GYM_EDITOR"] == "1" { return true }
        #endif
        return T3Composer.isT3(bundle) || bundle?.lowercased() == "app.openbot.desktop"
    }

    static func editor(in screen: Screen, window: Toolbox.Target, date: Date = Date()) -> (Anchor, Screen.Control)? {
        if assistantBundle(window.bundleID) {
            let fields = screen.controls.filter {
                $0.role == "TextArea" && !$0.isNamedInside && $0.isEnabled &&
                    QuickCommand.normal($0.label).contains(/^(?:message|escreva para|mensagem|ask anything|type a message)\b/)
            }
            guard fields.count == 1, let field = fields.first else { return nil }
            return (Anchor(window: window, title: screen.title, field: field.label, date: date, documentID: screen.documentID), field)
        }
        guard let chat = screen.chatName, let field = screen.composer, field.isEnabled else { return nil }
        return (Anchor(window: window, title: chat, field: field.label, date: date), field)
    }
}
