import Foundation

/// The user's spellings and optional corrections apply only to speech, before intent detection.
struct VoiceDictionary: Equatable, Codable {
    struct Entry: Identifiable, Equatable, Codable {
        let id: UUID
        let spelling: String
        let heardAs: String

        var forms: [String] { heardAs.isEmpty ? [spelling] : [spelling, heardAs] }
    }

    enum Problem: LocalizedError {
        case empty, duplicate(String), invalid
        var errorDescription: String? {
            switch self {
            case .empty: "Enter a word or phrase."
            case .duplicate(let word): "“\(word)” already has a spelling in your dictionary."
            case .invalid: "Use one line of up to 100 characters, including a letter or a number."
            }
        }
    }

    private(set) var entries: [Entry] = []

    private static func clean(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard trimmed.count <= 100, trimmed.contains(where: { $0.isLetter || $0.isNumber }),
              !trimmed.contains(where: \.isNewline) else { throw Problem.invalid }
        return trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    mutating func save(spelling: String, heardAs: String = "", editing id: UUID? = nil) throws {
        let preferred = try Self.clean(spelling)
        guard !preferred.isEmpty else { throw Problem.empty }
        let alternative = try Self.clean(heardAs)
        let entry = Entry(id: id ?? UUID(), spelling: preferred,
                          heardAs: AppIndex.fold(alternative) == AppIndex.fold(preferred) ? "" : alternative)
        let keys = Set(entry.forms.map(AppIndex.fold))
        if let other = entries.first(where: { $0.id != id && !keys.isDisjoint(with: $0.forms.map(AppIndex.fold)) }) {
            throw Problem.duplicate(other.spelling)
        }
        entries.removeAll { $0.id == id }
        entries.insert(entry, at: 0)
    }

    mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }

    /// Prioritize recent user words. All entries still participate in spelling correction.
    func hints(adding standard: [String]) -> [String] {
        guard !entries.isEmpty else { return Array(standard.prefix(100)) }
        var seen = Set<String>()
        var hints: [String] = []
        for word in entries.prefix(100).map(\.spelling) + standard where seen.insert(AppIndex.fold(word)).inserted {
            hints.append(word)
            if hints.count == 100 { break }
        }
        return hints
    }

    /// Match whole words in the original transcript. Longer phrases win and a replacement
    /// is never interpreted again. Keep original indices even with composed accents.
    func applying(to text: String) -> String {
        guard !entries.isEmpty, !text.isEmpty else { return text }
        func joins(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        var hits: [(range: Range<String.Index>, spelling: String)] = []
        for entry in entries {
            for form in entry.forms {
                var start = text.startIndex
                while start < text.endIndex, let match = text.range(of: form, options: [.caseInsensitive, .diacriticInsensitive],
                                                                   range: start..<text.endIndex), !match.isEmpty {
                    start = match.upperBound
                    if match.lowerBound > text.startIndex, joins(text[text.index(before: match.lowerBound)]) { continue }
                    if match.upperBound < text.endIndex, joins(text[match.upperBound]) { continue }
                    hits.append((match, entry.spelling))
                }
            }
        }
        guard !hits.isEmpty else { return text }
        hits.sort { $0.range.lowerBound == $1.range.lowerBound ? $0.range.upperBound > $1.range.upperBound : $0.range.lowerBound < $1.range.lowerBound }
        var output = "", cursor = text.startIndex
        for hit in hits where hit.range.lowerBound >= cursor {
            output += text[cursor..<hit.range.lowerBound] + hit.spelling
            cursor = hit.range.upperBound
        }
        return output + text[cursor...]
    }
}
