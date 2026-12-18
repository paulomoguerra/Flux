import Foundation

/// How close two texts are in meaning. Nil when this Mac has no model for them, and then only the words count.
protocol MeaningScoring: AnyObject {
    /// Cosine similarity, from -1 to 1.
    func similarity(_ a: String, _ b: String) -> Double?
    /// Drops every stored vector, so a line that was forgotten is not kept in memory either.
    func discardVectors()
}

/// Chooses what a request needs from the notes. A note is chosen because it shares words with the request, because its project is the
/// one in front, or because it means the same thing. Being recent alone never chooses it, and the text handed to a brain is bounded.
enum Recall {
    static let budget = 900
    static let limit = 6
    /// Above this many notes, meaning is not compared: the words decide, so a request stays quick.
    static let meaningLimit = 120

    /// Words that ask about the person rather than name anything: "lembra", "sabe", "qual"…, in the form the stems use.
    private static let asking: Set<String> = Set([
        "lembra", "lembre", "lembrar", "sabe", "saber", "voce", "qual", "quais", "como", "quando", "onde", "quem", "sobre", "diga",
        "fala", "remember", "know", "what", "when", "where", "who", "how", "tell", "about", "your", "you", "favor", "please",
    ].map { String($0.prefix(5)) })

    /// `app` is the app in front. A note about one app is only a candidate while that app is in front, and a note about a project only
    /// while the project is in front or the request shares words with it.
    static func select(_ notes: [Note], query: String, app: String?, activeProjects: Set<String>, meaning: MeaningScoring?,
                       budget: Int = Recall.budget, limit: Int = Recall.limit) -> [Note] {
        guard !notes.isEmpty else { return [] }
        let asked = MemoryStore.stems(query).subtracting(asking)
        let stems = notes.map { MemoryStore.stems($0.text) }
        // A word found in many notes says little about any of them.
        var frequency: [String: Int] = [:]
        for words in stems { for word in words { frequency[word, default: 0] += 1 } }
        let compareMeaning = meaning != nil && notes.count <= meaningLimit

        var scored: [(note: Note, score: Double)] = []
        for (index, note) in notes.enumerated() {
            let shared = asked.intersection(stems[index])
            var score = shared.reduce(0.0) { $0 + 1.0 / Double(max(1, frequency[$1] ?? 1)) }
            if case .app(let name) = note.scope {
                guard let app, MemoryGuard.words(name) == MemoryGuard.words(app) else { continue }
                score += 1.0
            }
            if case .project(let name) = note.scope {
                let inFront = activeProjects.contains(name)
                // A project's notes are not for other projects, and not for a request that does not mention this one.
                if !inFront && shared.isEmpty { continue }
                if inFront { score += 1.0 }
            }
            if compareMeaning, score < 0.9, let similarity = meaning?.similarity(query, note.text) {
                score += max(0, similarity - 0.45) * 4
            }
            // A note of low confidence needs a stronger reason to be used than one the person said.
            let needed = note.confidence == .low ? 1.5 : 0.9
            if score >= needed { scored.append((note, score)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.note.date > $1.note.date }

        var chosen: [Note] = []
        var used = 0
        for item in scored {
            let cost = item.note.text.count + 12
            guard used + cost <= budget else { continue }
            chosen.append(item.note)
            used += cost
            if chosen.count == limit { break }
        }
        return chosen
    }
}
