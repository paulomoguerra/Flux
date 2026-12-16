import Foundation

struct Fact: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var date: String

    static func == (a: Fact, b: Fact) -> Bool { a.text == b.text && a.date == b.date }
}

/// What Flux knows about the person, kept as a bullet list in `Me.md`.
/// Only things the person said are written here. Never anything read from the screen, the web or a tool.
struct MemoryStore {
    enum AddResult: Equatable { case added, duplicate, rejected }

    static let limit = 300
    private(set) var facts: [Fact] = []
    let file: URL

    init(file: URL) {
        self.file = file
        facts = Self.parse((try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }

    static func parse(_ markdown: String) -> [Fact] {
        markdown.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("- ") else { return nil }
            var text = String(trimmed.dropFirst(2))
            var date = ""
            if let comment = text.range(of: #"\s*<!--\s*(.*?)\s*-->\s*$"#, options: .regularExpression) {
                date = text[comment].replacingOccurrences(of: #"<!--|-->|\s"#, with: "", options: .regularExpression)
                text.removeSubrange(comment)
            }
            text = text.trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : Fact(text: text, date: date)
        }
    }

    var markdown: String {
        var lines = [
            "# About me", "",
            "What Flux has learned about you, from things you said. Edit or delete any line; Flux reads this file before it answers.", "",
        ]
        lines += facts.map { $0.date.isEmpty ? "- \($0.text)" : "- \($0.text) <!-- \($0.date) -->" }
        return lines.joined(separator: "\n") + "\n"
    }

    @discardableResult
    mutating func add(_ raw: String, on date: Date = Date()) -> AddResult {
        let text = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -•*\"'"))
        guard text.count >= 8, text.count <= 200, !text.contains("?") else { return .rejected }
        let words = Self.stems(text)
        guard words.count >= 2 else { return .rejected }
        if facts.contains(where: { Self.similarity(Self.stems($0.text), words) >= 0.7 }) { return .duplicate }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        facts.append(Fact(text: text, date: formatter.string(from: date)))
        if facts.count > Self.limit { facts.removeFirst(facts.count - Self.limit) }
        save()
        return .added
    }

    /// Removes every fact that mentions all the given words. Returns what was removed.
    @discardableResult
    mutating func forget(about query: String) -> [Fact] {
        let wanted = Self.stems(query)
        guard !wanted.isEmpty else { return [] }
        var removed = facts.filter { wanted.isSubset(of: Self.stems($0.text)) }
        if removed.isEmpty {
            // "my boss Carlos" should still find a fact that only says "boss".
            removed = facts.filter { !wanted.isDisjoint(with: Self.stems($0.text)) }
        }
        guard !removed.isEmpty else { return [] }
        facts.removeAll { fact in removed.contains(fact) }
        save()
        return removed
    }

    mutating func remove(id: UUID) {
        facts.removeAll { $0.id == id }
        save()
    }

    mutating func removeAll() {
        facts = []
        save()
    }

    /// The newest few facts, plus older ones that share words with what was just said.
    func relevant(to utterance: String, recent: Int = 8, matches: Int = 6) -> [Fact] {
        let newest = Array(facts.suffix(recent))
        let words = Self.stems(utterance)
        let older = facts.dropLast(recent)
            .map { (fact: $0, score: Self.stems($0.text).intersection(words).count) }
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
            .prefix(matches)
            .map(\.fact)
        return older + newest
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? markdown.write(to: file, atomically: true, encoding: .utf8)
    }

    private static let fillers: Set<String> = [
        "the", "a", "an", "of", "to", "in", "on", "is", "are", "and", "or", "my", "user", "users", "that", "his", "her", "their",
        "o", "os", "as", "um", "uma", "de", "do", "da", "dos", "das", "em", "no", "na", "que", "e", "ou", "meu", "minha",
        "usuario", "usuaria", "seu", "sua", "se", "para", "com", "por",
    ]

    static func contentWords(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return Set(folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count > 1 && !fillers.contains($0) })
    }

    /// Content words cut to five letters, so "limpa" and "limpar", or "chefe" and "chefes", count as the same word.
    static func stems(_ text: String) -> Set<String> {
        Set(contentWords(text).map { String($0.prefix(5)) })
    }

    static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(a.union(b).count)
    }
}
