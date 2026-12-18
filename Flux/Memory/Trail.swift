import Foundation

/// What was said and what Flux did, turn by turn, with how each step went. A brain starts every request with an empty head, so this is
/// all the past it has. The words typed for the user and the contents of windows stay out of it; the names of what was pressed are in.
struct Trail: Codable, Equatable {
    struct Act: Codable, Equatable {
        var text: String
        var ok: Bool
        /// What stopped it, in the words of the tool.
        var why: String?
    }

    struct Turn: Codable, Equatable {
        var at: Date
        var said: String
        var app: String?
        var window: String?
        var did: [Act] = []
        var told: String
        /// What the brain had answered, when Flux could not let it stand.
        var meant: String?
        var ok: Bool

        var acted: Bool { did.contains { $0.ok && !Trail.reads($0.text) } }
    }

    static let most = 10
    static let lifetime: TimeInterval = 45 * 60
    static let budget = 2_800
    private(set) var turns: [Turn] = []

    static func reads(_ act: String) -> Bool { ["find", "look"].contains(act.split(separator: " ").first.map(String.init) ?? "") || Toolbox.harmless.contains(act.split(separator: " ").first.map(String.init) ?? "") }

    mutating func add(_ turn: Turn) {
        var turn = turn
        turn.said = String(WorkingMemory.clean(turn.said).prefix(400))
        turn.told = String(WorkingMemory.clean(turn.told).prefix(400))
        turn.meant = turn.meant.map { String(WorkingMemory.clean($0).prefix(300)) }
        turn.did = turn.did.suffix(8).map { Act(text: String(WorkingMemory.clean($0.text).prefix(110)), ok: $0.ok, why: $0.why.map { String(WorkingMemory.clean($0).prefix(160)) }) }
        turns = Array((recent(turn.at) + [turn]).suffix(Self.most))
    }

    func recent(_ now: Date) -> [Turn] { turns.filter { (0..<Self.lifetime).contains(now.timeIntervalSince($0.at)) } }

    /// Where Flux last did something, which is where "aperta play" most likely is.
    func place(_ now: Date) -> Turn? { recent(now).last { $0.acted && $0.app != nil } }

    // MARK: - For a brain

    func text(now: Date, budget: Int = Trail.budget) -> String {
        var lines: [String] = [], left = budget
        // The newest are kept whole; the oldest go first when there is no room.
        for turn in recent(now).reversed() {
            let line = Self.line(turn, now: now)
            guard line.count <= left else { break }
            left -= line.count
            lines.insert(line, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    private static func line(_ turn: Turn, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(turn.at)))
        var line = "- \(seconds < 90 ? "\(seconds) s" : "\(seconds / 60) min") ago"
        if let app = turn.app { line += ", in \(app.trimmingCharacters(in: .controlCharacters))\(turn.window.map { $0.isEmpty || $0 == app ? "" : " (“\($0.prefix(50))”)" } ?? "")" }
        line += ". They said: “\(turn.said)”."
        if !turn.did.isEmpty { line += " You did: " + turn.did.map { $0.ok ? $0.text : "\($0.text) — FAILED\($0.why.map { ": \($0)" } ?? "")" }.joined(separator: "; ") + "." }
        line += turn.told.isEmpty ? " They stopped it." : " You told them: “\(turn.told)”."
        if let meant = turn.meant { line += " (You had meant to say: “\(meant)”.)" }
        return line
    }

    // MARK: - A request that leans on the one before

    /// "Não, era o contrato", "faz a mesma coisa com a planilha", "de novo", "eu pedi pra fechar".
    static func leansBack(_ text: String) -> Bool {
        guard !text.contains("?") else { return false }
        let words = QuickCommand.normal(text)
        return words.contains(/^(?:nao|no|errado|opa|quer dizer|na verdade|ou melhor|actually|wrong)\b/)
            || words.contains(/^(?:era|e) (?:o|a|os|as|no|na|pra|para|com)\b|^(?:tambem|also|again)\b|\b(?:tambem|too|again|de novo|outra vez|novamente)$/)
            || words.contains(/\b(?:(?:a )?mesma coisa|eu (?:pedi|falei|disse|mandei|quis|queria)|(?:faz|faca) isso|the same|i (?:said|asked|meant))\b/)
    }

    /// "Não, era…" and "não era isso" put something right. "Não envia" forbids it, and the two differ by a pause or by what follows.
    private static func corrected(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let opening = trimmed.range(of: #"(?i)^(?:n[ãa]o|no|errado|opa|wrong)(?:\s*[,.!;:…]+\s*|\s+(?=(?:era|foi|é|eh|it was|i (?:said|meant))\b))"#, options: .regularExpression) {
            return String(trimmed[opening.upperBound...])
        }
        return trimmed
    }

    /// The order that stands behind such a request, so that what it authorized is not asked for a second time. Never behind a refusal.
    func order(behind text: String, now: Date = Date()) -> String? {
        guard Self.leansBack(text), let rest = Self.corrected(text), !rest.isEmpty, !Negation.refuses(rest) else { return nil }
        for turn in recent(now).suffix(4).reversed() where now.timeIntervalSince(turn.at) < 240 {
            if Self.leansBack(turn.said) {
                // "Não envia" in between took the order back.
                if let said = Self.corrected(turn.said), Negation.refuses(said) { return nil }
                continue
            }
            if Negation.refuses(turn.said) { return nil }
            // A question in between changes nothing.
            if turn.acted || Agent.looksLikeAnOrder(turn.said) { return turn.said }
        }
        return nil
    }
}
