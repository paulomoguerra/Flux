import Foundation

/// One thing Flux managed to do in an app, written as the steps that worked.
struct Recipe: Equatable {
    var request: String
    var steps: [String]
    var uses = 1
    var failures = 0
    var updated = ""
}

/// What is known about operating one app: free-form notes and saved recipes.
struct AppSkill: Equatable {
    var app: String
    var notes: [String] = []
    var recipes: [Recipe] = []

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
                current = Recipe(request: String(line.dropFirst(4)), steps: [])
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
        for recipe in recipes {
            lines += ["### \(recipe.request)"]
            lines += recipe.steps.map { "- \($0)" }
            lines += ["<!-- uses: \(recipe.uses), failures: \(recipe.failures), updated: \(recipe.updated) -->", ""]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Saves steps that worked. A request close to an existing one replaces it and counts as another use.
    mutating func record(request: String, steps: [String], on date: Date = Date()) {
        let title = request.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).prefix(90)
        guard !title.isEmpty, !steps.isEmpty else { return }
        let stamp = ActivityLog.key(for: date)
        let words = MemoryStore.stems(String(title))
        if let index = recipes.firstIndex(where: { MemoryStore.similarity(MemoryStore.stems($0.request), words) >= 0.6 }) {
            recipes[index].steps = steps
            recipes[index].uses += 1
            recipes[index].updated = stamp
        } else {
            recipes.append(Recipe(request: String(title), steps: steps, updated: stamp))
        }
        if recipes.count > Self.recipeLimit {
            recipes.sort { ($0.uses, $0.updated) > ($1.uses, $1.updated) }
            recipes = Array(recipes.prefix(Self.recipeLimit))
        }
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

    func bestRecipes(for request: String, count: Int = 2) -> [Recipe] {
        let words = MemoryStore.stems(request)
        return recipes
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

    func save(_ skill: AppSkill) {
        try? FileManager.default.createDirectory(at: learned, withIntermediateDirectories: true)
        var skill = skill
        skill.notes = []
        try? skill.markdown.write(to: file(for: skill.app), atomically: true, encoding: .utf8)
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
            let count = AppSkill.parse((try? String(contentsOf: url, encoding: .utf8)) ?? "", app: "").recipes.count
            if count > 0 {
                apps += 1
                recipes += count
            }
        }
        return (apps, recipes)
    }
}
