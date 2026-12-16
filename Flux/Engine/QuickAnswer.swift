import Foundation

/// Questions with one exact answer that code knows better than a small model: the time, the date and plain arithmetic.
enum QuickAnswer {
    static func reply(to text: String, now: Date = Date(), language: Lang) -> String? {
        let asked = QuickCommand.normal(SpokenNumber.digits(in: text.replacingOccurrences(of: "%", with: " por cento")))
        if timeQuestions.contains(asked) { return time(now, language) }
        if dateQuestions.contains(asked) { return date(now, language) }
        return sum(asked, language)
    }

    private static let timeQuestions: Set<String> = [
        "que horas sao", "que hora e", "que horas sao essas", "sao que horas", "me diz as horas", "me fala as horas", "me diz que horas sao", "qual a hora", "qual e a hora",
        "what time is it", "what is the time", "whats the time", "what's the time", "tell me the time",
    ]
    private static let dateQuestions: Set<String> = [
        "que dia e hoje", "hoje e que dia", "qual a data de hoje", "qual e a data de hoje", "que data e hoje", "que dia da semana e hoje", "em que dia estamos",
        "what day is it", "what day is it today", "what is today's date", "whats the date", "what's the date", "what is the date",
    ]

    private static func formatted(_ date: Date, _ language: Lang, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language == .pt ? "pt_BR" : "en_US")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static func time(_ now: Date, _ language: Lang) -> String {
        language == .pt ? "São \(formatted(now, .pt, "HH:mm"))." : "It's \(formatted(now, .en, "h:mm a"))."
    }

    private static func date(_ now: Date, _ language: Lang) -> String {
        language == .pt ? "Hoje é \(formatted(now, .pt, "EEEE, d 'de' MMMM 'de' yyyy"))." : "Today is \(formatted(now, .en, "EEEE, MMMM d, yyyy"))."
    }

    // MARK: - Arithmetic

    private static let number = #"(-?\d+(?:[.,]\d+)?)"#

    /// "quanto e 17 vezes 3", "15 por cento de 240", "what is 12 divided by 4". Two numbers and one operation; anything longer is the brain's.
    private static func sum(_ asked: String, _ language: Lang) -> String? {
        let opening = #"^(?:quanto (?:e|da|sao|fica|seria)|qual e|calcula|calcule|me diz quanto e|what is|what's|whats|how much is|calculate)?\s*"#
        func read(_ middle: String) -> (Double, Double)? {
            guard let regex = try? NSRegularExpression(pattern: opening + number + #"\s*"# + middle + #"\s*"# + number + "$"),
                  let match = regex.firstMatch(in: asked, range: NSRange(asked.startIndex..., in: asked)),
                  let first = Range(match.range(at: 1), in: asked), let second = Range(match.range(at: 2), in: asked),
                  let a = value(String(asked[first])), let b = value(String(asked[second])) else { return nil }
            return (a, b)
        }
        let result: Double
        if let (a, b) = read(#"(?:por cento de|percent of)"#) { result = a * b / 100 }
        else if let (a, b) = read(#"(?:vezes|x|×|\*|times|multiplicado por|multiplied by)"#) { result = a * b }
        else if let (a, b) = read(#"(?:mais|\+|plus)"#) { result = a + b }
        else if let (a, b) = read(#"(?:menos|-|−|minus)"#) { result = a - b }
        else if let (a, b) = read(#"(?:dividido por|÷|/|divided by)"#) {
            guard b != 0 else { return language == .pt ? "Não dá para dividir por zero." : "You can't divide by zero." }
            result = a / b
        } else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: language == .pt ? "pt_BR" : "en_US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 4
        guard let shown = formatter.string(from: NSNumber(value: result)) else { return nil }
        return language == .pt ? "Dá \(shown)." : "That's \(shown)."
    }

    /// "1.500" is fifteen hundred in Portuguese, "1.5" is one and a half, and a comma is always the decimal one.
    private static func value(_ text: String) -> Double? {
        let parts = text.split(separator: ".")
        if parts.count == 2, parts[1].count == 3, parts[0] != "0", parts[0] != "-0", !text.contains(",") { return Double(parts.joined()) }
        return Double(text.replacingOccurrences(of: ",", with: "."))
    }
}

/// Numbers said in words, as some recognizers write them: "setecentos e vinte p" → "720 p". Not for text to be typed.
enum SpokenNumber {
    private static let values: [String: Int] = {
        var all = ["zero": 0, "um": 1, "uma": 1, "dois": 2, "duas": 2, "tres": 3, "quatro": 4, "cinco": 5, "seis": 6, "sete": 7, "oito": 8, "nove": 9, "dez": 10, "onze": 11, "doze": 12,
                   "treze": 13, "quatorze": 14, "catorze": 14, "quinze": 15, "dezesseis": 16, "dezessete": 17, "dezoito": 18, "dezenove": 19, "cem": 100, "cento": 100]
        for (index, name) in ["vinte", "trinta", "quarenta", "cinquenta", "sessenta", "setenta", "oitenta", "noventa"].enumerated() { all[name] = (index + 2) * 10 }
        for (index, name) in ["duzent", "trezent", "quatrocent", "quinhent", "seiscent", "setecent", "oitocent", "novecent"].enumerated() {
            all[name + "os"] = (index + 2) * 100
            all[name + "as"] = (index + 2) * 100
        }
        return all
    }()

    static func digits(in text: String) -> String {
        let words = text.matches(of: /\p{L}+/).map { (word: AppIndex.fold(String($0.0)), range: $0.range) }
        var out = "", copied = text.startIndex, at = 0
        while at < words.count {
            // "Por cento" is a unit, not a hundred.
            if words[at].word == "por", at + 1 < words.count, words[at + 1].word == "cento" { at += 2; continue }
            var total = 0, part = 0, end = at, last = -1, room = Int.max
            while end < words.count {
                let word = words[end].word
                // Each word has to fit under the one before: "cento e vinte" is one number, "seis e trinta" is two.
                if let value = values[word], value < room { part += value; room = value >= 100 ? 100 : value >= 20 ? 10 : 0 }
                else if word == "mil", total == 0 { total = max(part, 1) * 1000; part = 0; room = 1000 }
                else if word == "e", last == end - 1, end + 1 < words.count, let next = values[words[end + 1].word], next < room { end += 1; continue }
                else { break }
                last = end
                end += 1
            }
            // "Um" alone is an article.
            guard last >= at, !(last == at && ["um", "uma"].contains(words[at].word)) else { at += 1; continue }
            out += text[copied..<words[at].range.lowerBound] + String(total + part)
            copied = words[last].range.upperBound
            at = last + 1
        }
        return out + text[copied...]
    }
}
