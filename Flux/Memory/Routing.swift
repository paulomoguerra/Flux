import Foundation

/// Reads the words said after "lembra que" or "remember that", and decides which file the sentence goes to. Nothing here saves anything.
enum Routing {
    enum Destination: Equatable {
        /// About the person: Me.md.
        case fact
        /// How the person likes things: Preferences.md.
        case preference
        /// What Flux was taught or corrected on: Learnings.md. Never replayed as an order.
        case lesson
        /// A note about one project: Projects/<name>.md.
        case project(String)
    }

    struct Parsed: Equatable {
        let destination: Destination
        let text: String
    }

    /// "no projeto P, X" is a project note, "aprende que X" is a lesson, a sentence that starts like a like or a dislike is a preference,
    /// and anything else is a fact about the person. "aprende que no projeto P, X" is a project note: the project wins over the lesson.
    static func parse(_ raw: String) -> Parsed {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rest = groups(text, #"^(?:aprende|aprenda|learn)\s+que\s+(.+)$"#)?.first, !rest.isEmpty {
            return projectNote(rest) ?? Parsed(destination: .lesson, text: rest)
        }
        return projectNote(text) ?? Parsed(destination: isPreference(text) ? .preference : .fact, text: text)
    }

    /// "no projeto P, X" (or "for project P, X"): the project's name and the note. Nil when the sentence does not start that way.
    private static func projectNote(_ text: String) -> Parsed? {
        guard let found = groups(text, #"^(?:(?:no|na|em|para o)\s+projeto|(?:for|in)\s+(?:the\s+)?project)\s+([^,:]{1,40}?)\s*[,:]\s*(.+)$"#),
              found.count == 2 else { return nil }
        let name = found[0].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !found[1].isEmpty else { return nil }
        return Parsed(destination: .project(name), text: found[1])
    }

    static func isPreference(_ text: String) -> Bool {
        MemoryGuard.fold(text).range(of: #"^(prefiro|gosto|nao gosto|quero que voce|i prefer|i like|i dont like|i do not like|i want you to|the user (prefers|likes|dislikes|does not like|doesnt like)|o usuario (prefere|gosta|nao gosta)|a usuaria (prefere|gosta|nao gosta))\b"#, options: .regularExpression) != nil
    }

    /// "Não era isso, o certo é abrir o Safari": what is right, when the person says the last answer was wrong. Nil otherwise.
    /// It needs both the complaint and the right answer, so an ordinary "o certo é" does not count.
    static func correction(in said: String) -> String? {
        guard MemoryGuard.fold(said).range(of: #"\b(errad[oa]s?|nao era|nao e isso|nao foi isso|nao foi|wrong|not what i|that is not|thats not|that was not)\b"#, options: .regularExpression) != nil,
              let right = groups(said, #"\b(?:o certo|o correto|deveria|the right one|the correct one|it should)\s+(?:e|é|seria|ser|is|be)?\s*(.{3,160}?)\s*[.!?]*\s*$"#)?.first,
              right.count >= 3 else { return nil }
        return right
    }

    /// The text of each capture group, in order. Nil when the pattern does not match.
    private static func groups(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}
