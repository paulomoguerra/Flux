import Foundation

/// The notes kept in one Markdown file: `Me.md` for facts, and the same shape for preferences, lessons and projects. Every change is read
/// from the file first and written back by line, so what another editor or the person wrote in between is not lost.
struct MemoryStore {
    enum AddResult: Equatable {
        case added
        /// A newer sentence the person wrote replaced an older line Flux had written. The old line stays in the file as superseded.
        case replaced
        case duplicate
        case rejected
        /// A guess that may contradict something already kept. It is not stored.
        case conflict
        /// A sentence the person wrote that conflicts with a line they wrote by hand. It is stored as a conflict, not used, and the
        /// hand line keeps its priority.
        case conflictHeld
        /// The file could not be written, so nothing changed. The reason is also in `lastError`.
        case notSaved(MemoryError)
    }

    /// Active lines per file. Past it, the oldest lines Flux wrote are archived: kept in the file, no longer used.
    static let limit = 300
    static let aboutMeSeed = """
    # About me

    What Flux has learned about you, from things you said. Edit or delete any line; Flux reads this file before it answers.

    """

    let file: URL
    /// The scope given to every line of the file that has none of its own. Project files use it.
    let scope: Note.Scope
    private var book: NoteFile
    /// Why the last change did not happen, or nil. Each change resets it first, so a nil after a call means the change was written.
    private(set) var lastError: MemoryError?

    init(file: URL, seed: String = MemoryStore.aboutMeSeed, scope: Note.Scope = .everywhere) {
        self.file = file
        self.scope = scope
        book = NoteFile(file: file, seed: seed)
    }

    /// Every note in the file, whatever its state.
    var notes: [Note] {
        book.notes.map { note in
            var note = note
            if note.scope == .everywhere { note.scope = scope }
            return note
        }
    }

    /// The active notes, in the order they were written. Superseded, archived and conflicting ones stay in the file only.
    var facts: [Fact] { notes.filter { $0.state == .active } }

    var markdown: String { book.text }

    static func parse(_ markdown: String) -> [Fact] {
        markdown.components(separatedBy: "\n").compactMap(NoteLine.parse)
    }

    @discardableResult
    mutating func add(_ raw: String, on date: Date = Date(), source: Note.Source = .said, confidence: Note.Confidence = .high,
                      scope: Note.Scope? = nil, note: String = "") -> AddResult {
        lastError = nil
        let text = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -•*\"'"))
        guard text.count >= 8, text.count <= 200, !text.contains("?") else { return .rejected }
        let words = Self.stems(text)
        guard words.count >= 2, MemoryGuard.storable(text) == .allowed else { return .rejected }

        let active = notes.filter { $0.state == .active }
        let held = notes.filter { $0.state == .conflict }
        if (active + held).contains(where: { Self.similarity(Self.stems($0.text), words) >= 0.7 }) { return .duplicate }

        // A guess never changes what is kept: it is not stored when it may contradict anything already active.
        let guess = source != .said || confidence != .high
        if guess, active.contains(where: { Self.sameThing($0.text, text, lax: true) }) { return .conflict }

        let fresh = Note(text: text, date: Self.day(date), source: source, confidence: confidence, scope: scope ?? self.scope,
                         state: .active, note: note)
        var result = AddResult.added
        if let rival = active.first(where: { Self.sameThing($0.text, text) }) {
            // A line the person wrote by hand keeps its priority: the new sentence waits, unused, beside it.
            if rival.manual {
                var waiting = fresh
                waiting.state = .conflict
                waiting.note = "conflicts with a line you wrote; not used"
                book.append(waiting)
                if let error = book.commit() {
                    lastError = error
                    return .notSaved(error)
                }
                return .conflictHeld
            }
            var old = rival
            old.state = .superseded
            old.note = "replaced by a newer line, \(Self.day(date))"
            book.replace(old)
            result = .replaced
        }

        book.append(fresh)
        // Bounded: past the limit, the oldest active lines Flux wrote are archived. A line the person wrote is never archived.
        let activeNow = book.notes.filter { $0.state == .active }
        let excess = activeNow.count - Self.limit
        if excess > 0 {
            for oldest in activeNow.filter({ !$0.manual }).prefix(excess) {
                var archived = oldest
                archived.state = .archived
                archived.note = "over the limit of \(Self.limit) active lines"
                book.replace(archived)
            }
        }
        if let error = book.commit() {
            lastError = error
            return .notSaved(error)
        }
        return result
    }

    /// Removes every note that mentions all the given words, in any state. When none does, the active ones that share a word go.
    /// Returns what was removed. Empty when nothing matched, or when the file could not be written: `lastError` tells the two apart.
    @discardableResult
    mutating func forget(about query: String) -> [Note] {
        lastError = nil
        let wanted = Self.stems(query)
        guard !wanted.isEmpty else { return [] }
        let all = notes
        var removed = all.filter { wanted.isSubset(of: Self.stems($0.text)) }
        if removed.isEmpty {
            // "my boss Carlos" should still find a fact that only says "boss".
            removed = all.filter { $0.state == .active && !wanted.isDisjoint(with: Self.stems($0.text)) }
        }
        guard !removed.isEmpty else { return [] }
        for note in removed { book.remove(id: note.id) }
        if let error = book.commit() {
            lastError = error
            return []
        }
        return removed
    }

    mutating func remove(id: UUID) {
        lastError = nil
        book.remove(id: id)
        lastError = book.commit()
    }

    mutating func removeAll() {
        lastError = nil
        for note in book.notes { book.remove(id: note.id) }
        lastError = book.commit()
    }

    /// The newest few facts, plus older ones that share words with what was just said. Kept for callers that predate `Mind.context`;
    /// Flux itself now chooses with `Recall`, which does not add the newest facts for their own sake.
    func relevant(to utterance: String, recent: Int = 8, matches: Int = 6) -> [Fact] {
        let active = facts
        let newest = Array(active.suffix(recent))
        let words = Self.stems(utterance)
        let older = active.dropLast(recent)
            .map { (fact: $0, score: Self.stems($0.text).intersection(words).count) }
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
            .prefix(matches)
            .map(\.fact)
        return older + newest
    }

    /// Two sentences about the same thing, such as "Eu moro em Curitiba" and "Eu moro em São Paulo": the same first word, at least two
    /// words in common, and most words in common. A rule on words only: it can be wrong, and a wrong match is a line kept as superseded.
    static func sameThing(_ a: String, _ b: String, lax: Bool = false) -> Bool {
        let x = stems(a), y = stems(b)
        let shared = x.intersection(y).count
        let overlap = similarity(x, y)
        // A guess is compared more widely than what was said: the same first word and one shared word, or two shared words.
        if lax { return (firstWord(a) == firstWord(b) && shared >= 1 && overlap >= 0.3) || (shared >= 2 && overlap >= 0.25) }
        return shared >= 2 && overlap >= 0.4 && firstWord(a) == firstWord(b)
    }

    static func firstWord(_ text: String) -> String? {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let words = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.first { $0.count > 1 && !fillers.contains($0) }.map { String($0.prefix(5)) }
    }

    private static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let fillers: Set<String> = [
        "the", "a", "an", "of", "to", "in", "on", "is", "are", "and", "or", "my", "user", "users", "that", "his", "her", "their",
        "o", "os", "as", "um", "uma", "de", "do", "da", "dos", "das", "em", "no", "na", "que", "e", "ou", "meu", "minha",
        "usuario", "usuaria", "seu", "sua", "se", "para", "com", "por", "chamado", "chamada", "chamados", "chamadas",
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
