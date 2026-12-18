import Foundation

/// One thing Flux managed to do in an app, written as the steps that worked.
struct Recipe: Equatable {
    /// How the recipe was learned. `observed`: it worked, and is only a hint until it has worked twice. `taught`: the person asked for
    /// it. `verified`: it worked after a failure, another way.
    enum Source: String, Equatable { case observed, taught, verified }

    var request: String
    var steps: [String]
    var uses = 1
    var failures = 0
    var updated = ""
    var source = Source.observed
    /// Past the limit of active recipes. Kept in the file under "Archived", never shown or replayed.
    var archived = false

    /// Whether the recipe may be replayed as a method. It must be plain, not archived, and either taught or verified, or seen working twice.
    var replayable: Bool {
        !archived && MemoryGuard.recipeBlockReason(request: request, steps: steps) == nil && (source != .observed || uses >= 2)
    }
}

/// What is known about operating one app: free-form notes and saved recipes.
struct AppSkill: Equatable {
    var app: String
    var notes: [String] = []
    var recipes: [Recipe] = []

    /// Active recipes per app. Past it, the least used and oldest are archived in the same file, not dropped.
    static let recipeLimit = 20

    static func parse(_ markdown: String, app: String) -> AppSkill {
        var skill = AppSkill(app: app)
        var section = ""
        var current: Recipe?
        func close() {
            if let recipe = current, !recipe.steps.isEmpty { skill.recipes.append(recipe) }
            current = nil
        }
        for raw in markdown.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("### ") {
                close()
                current = Recipe(request: String(line.dropFirst(4)), steps: [], archived: section == "archived")
            } else if line.hasPrefix("## ") {
                close()
                section = line.dropFirst(3).lowercased()
            } else if line.hasPrefix("# ") {
                skill.app = String(line.dropFirst(2))
            } else if line.hasPrefix("<!--"), current != nil {
                current?.uses = Self.number(after: "uses:", in: line) ?? 1
                current?.failures = Self.number(after: "failures:", in: line) ?? 0
                if let range = line.range(of: #"updated:\s*([0-9-]+)"#, options: .regularExpression) {
                    current?.updated = line[range].replacingOccurrences(of: "updated:", with: "").trimmingCharacters(in: .whitespaces)
                }
                if let range = line.range(of: #"source:\s*([a-z]+)"#, options: .regularExpression) {
                    let word = line[range].replacingOccurrences(of: "source:", with: "").trimmingCharacters(in: .whitespaces)
                    current?.source = Recipe.Source(rawValue: word) ?? .observed
                }
            } else if line.hasPrefix("- ") {
                let item = String(line.dropFirst(2))
                if current != nil { current?.steps.append(item) } else if section == "notes" { skill.notes.append(item) }
            }
        }
        close()
        return skill
    }

    private static func number(after key: String, in line: String) -> Int? {
        guard let range = line.range(of: key) else { return nil }
        return Int(line[range.upperBound...].prefix { $0 == " " || $0.isNumber }.trimmingCharacters(in: .whitespaces))
    }

    var markdown: String {
        var lines = ["# \(app)", "", "What Flux learned to do in this app. To teach it something, write a file in the folder above this one.", "", "## Notes"]
        lines += notes.map { "- \($0)" }
        lines += ["", "## Recipes"]
        for recipe in recipes where !recipe.archived {
            lines += Self.block(recipe)
        }
        let archived = recipes.filter(\.archived)
        if !archived.isEmpty {
            lines += ["", "## Archived", "Kept for the record: never shown or replayed.", ""]
            for recipe in archived { lines += Self.block(recipe) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func block(_ recipe: Recipe) -> [String] {
        ["### \(recipe.request)"] + recipe.steps.map { "- \($0)" }
            + ["<!-- uses: \(recipe.uses), failures: \(recipe.failures), updated: \(recipe.updated), source: \(recipe.source.rawValue) -->", ""]
    }

    /// Saves steps that worked. A request close to an existing one replaces it and counts as another use. Returns false, and saves
    /// nothing, when the request or the steps are not fit to keep: a negated request, a secret, or nothing to repeat.
    @discardableResult
    mutating func record(request: String, steps: [String], on date: Date = Date(), source: Recipe.Source = .observed) -> Bool {
        let title = request.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).prefix(90)
        guard !title.isEmpty, !steps.isEmpty else { return false }
        guard MemoryGuard.recipeBlockReason(request: String(title), steps: steps) == nil else { return false }
        let stamp = ActivityLog.key(for: date)
        let words = MemoryStore.stems(String(title))
        if let index = recipes.firstIndex(where: { !$0.archived && MemoryStore.similarity(MemoryStore.stems($0.request), words) >= 0.6 }) {
            recipes[index].steps = steps
            recipes[index].uses += 1
            recipes[index].updated = stamp
            if source != .observed { recipes[index].source = source }
        } else {
            recipes.append(Recipe(request: String(title), steps: steps, updated: stamp, source: source))
        }
        archiveOverflow()
        return true
    }

    /// Past the limit, the least used and oldest recipes are archived: they stay in the file and are no longer used.
    private mutating func archiveOverflow() {
        let active = recipes.indices.filter { !recipes[$0].archived }
        let excess = active.count - Self.recipeLimit
        guard excess > 0 else { return }
        let victims = active.sorted { (recipes[$0].uses, recipes[$0].updated) < (recipes[$1].uses, recipes[$1].updated) }.prefix(excess)
        for index in victims { recipes[index].archived = true }
    }

    /// The person said the last attempt failed. A recipe used once is dropped; a proven one gets a strike first.
    mutating func demote(request: String) -> Bool {
        let words = MemoryStore.stems(request)
        guard let index = recipes.firstIndex(where: { MemoryStore.similarity(MemoryStore.stems($0.request), words) >= 0.6 }) else {
            return false
        }
        recipes[index].failures += 1
        if recipes[index].uses <= 1 || recipes[index].failures >= 2 {
            recipes.remove(at: index)
            return true
        }
        return false
    }

    /// Recipes close to the request that may be shown as hints. Archived and blocked ones never are.
    func bestRecipes(for request: String, count: Int = 2) -> [Recipe] {
        let words = MemoryStore.stems(request)
        return recipes
            .filter { !$0.archived && MemoryGuard.recipeBlockReason(request: $0.request, steps: $0.steps) == nil }
            .map { (recipe: $0, score: MemoryStore.similarity(MemoryStore.stems($0.request), words)) }
            .filter { $0.score >= 0.3 }
            .sorted { $0.score > $1.score }
            .prefix(count)
            .map(\.recipe)
    }

    /// What the brain is shown before it works in this app: hints, never commands. Every step still goes through the gate.
    func hints(for request: String) -> String? {
        var lines = notes.prefix(8).map { "- \($0)" }
        for recipe in bestRecipes(for: request) {
            lines.append("- A similar request (\"\(recipe.request)\") worked with these steps: " + recipe.steps.joined(separator: "; ") + ".")
        }
        guard !lines.isEmpty else { return nil }
        return "Notes from earlier work in \(app):\n" + lines.joined(separator: "\n")
    }
}

/// Reads and writes the per-app skill files in the vault.
struct SkillBook {
    let folder: URL

    /// What Flux learns goes to a folder of its own, so a file written by hand is only ever read.
    private var learned: URL { folder.appendingPathComponent("Learned", isDirectory: true) }

    func file(for app: String) -> URL { learned.appendingPathComponent(Vault.fileName(for: app)) }

    func skill(for app: String) -> AppSkill {
        let text = (try? String(contentsOf: file(for: app), encoding: .utf8)) ?? ""
        var skill = AppSkill.parse(text, app: app)
        let byHand = (try? String(contentsOf: folder.appendingPathComponent(Vault.fileName(for: app)), encoding: .utf8)) ?? ""
        skill.notes = AppSkill.parse(byHand, app: app).notes
        return skill
    }

    /// Writes the app's learned file. Returns nil when it was written; otherwise the reason names the file only.
    @discardableResult
    func save(_ skill: AppSkill) -> MemoryError? {
        let target = file(for: skill.app)
        let name = "Skills/Learned/" + target.lastPathComponent
        let link = try? target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
        guard link != true else { return .linkRefused(file: name) }
        do {
            try FileManager.default.createDirectory(at: learned, withIntermediateDirectories: true)
            var skill = skill
            skill.notes = []
            try skill.markdown.write(to: target, atomically: true, encoding: .utf8)
            return nil
        } catch {
            return .writeFailed(file: name)
        }
    }

    /// The general notes in `Mac.md`, shown to the brain on every request.
    func generalNotes(limit: Int = 10) -> [String] {
        Array(skill(for: "Mac").notes.prefix(limit))
    }

    var counts: (apps: Int, recipes: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(at: learned, includingPropertiesForKeys: nil)) ?? []
        var apps = 0
        var recipes = 0
        for url in files where url.pathExtension == "md" && url.lastPathComponent != "Mac.md" {
            let count = AppSkill.parse((try? String(contentsOf: url, encoding: .utf8)) ?? "", app: "").recipes.filter { !$0.archived }.count
            if count > 0 {
                apps += 1
                recipes += count
            }
        }
        return (apps, recipes)
    }
}
