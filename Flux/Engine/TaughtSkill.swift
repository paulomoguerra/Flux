import Foundation

/// A routine a person taught by showing it: an ordered list of apps to bring forward and named controls to press.
/// It is kept as Markdown in the vault folder `Ensinadas`, which the brain never reads as knowledge.
struct TaughtSkill: Equatable {
    static let marker = "flux-ensinada: 1"
    static let maxSteps = 40

    var name: String
    var createdAt: Date
    var steps: [TaughtStep]

    /// Writes the file. Only what a replay needs: no text, keys, positions or screen content.
    func markdown() -> String {
        var lines = [
            "---", Self.marker, "nome: \"\(AutomationText.line(name, limit: 80).replacingOccurrences(of: "\"", with: "'"))\"",
            "criada: \(ISO8601DateFormatter().string(from: createdAt))", "---", "# \(AutomationText.line(name, limit: 80))", "",
            "Ensinada pelo Flux. Cada passo abre um app ou aperta um botão ou item de menu com este nome. Não guarda texto digitado, teclas, telas nem posições.",
            "", "## Passos",
        ]
        for (index, step) in steps.enumerated() {
            switch step.kind {
            case .focus: lines.append("\(index + 1). foco | \(step.bundleID) | \(step.app)")
            case .press: lines.append("\(index + 1). clique | \(step.bundleID) | \(step.app) | \(step.role) | \(step.label)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Reads a file Flux wrote. Anything else, or any step that does not fit the format, is refused rather than guessed.
    static func parse(_ text: String) -> TaughtSkill? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", lines.contains(marker) else { return nil }
        guard let nameLine = lines.first(where: { $0.hasPrefix("nome: \"") && $0.hasSuffix("\"") }) else { return nil }
        let name = AutomationText.line(String(nameLine.dropFirst("nome: \"".count).dropLast()), limit: 80)
        guard !name.isEmpty else { return nil }
        let created = lines.first(where: { $0.hasPrefix("criada: ") }).flatMap { ISO8601DateFormatter().date(from: String($0.dropFirst("criada: ".count))) } ?? Date()
        var steps: [TaughtStep] = []
        var inSteps = false
        for line in lines {
            if line == "## Passos" { inSteps = true; continue }
            guard inSteps, line.range(of: #"^\d+\. "#, options: .regularExpression) != nil else { continue }
            let parts = line.replacingOccurrences(of: #"^\d+\. "#, with: "", options: .regularExpression).components(separatedBy: " | ")
            switch parts.first {
            case "foco" where parts.count == 3:
                steps.append(.focus(app: parts[2], bundleID: parts[1]))
            case "clique" where parts.count == 5:
                let step = TaughtStep.press(app: parts[2], bundleID: parts[1], role: parts[3], label: parts[4])
                guard !step.label.isEmpty, !step.role.isEmpty else { return nil }
                steps.append(step)
            default:
                return nil
            }
        }
        guard !steps.isEmpty, steps.count <= maxSteps else { return nil }
        return TaughtSkill(name: name, createdAt: created, steps: steps)
    }
}

/// Keeps taught skills in one folder and touches only files it recognises as its own.
struct TaughtSkillStore {
    enum Failure: Error, Equatable { case exists, unreadable }

    let folder: URL

    /// Skills on disk, in name order. Files without the marker, or that do not parse, are left alone.
    func all() -> [TaughtSkill] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }
            .compactMap { url -> TaughtSkill? in
                guard let data = try? Data(contentsOf: url), data.count <= 64 * 1024, let text = String(data: data, encoding: .utf8) else { return nil }
                return TaughtSkill.parse(text)
            }
            .sorted { $0.name < $1.name }
    }

    func file(for name: String) -> URL {
        folder.appendingPathComponent(AutomationText.slug(name) + ".md")
    }

    /// A new file only: an existing file, even one with the same name, is never replaced silently.
    func save(_ skill: TaughtSkill) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = file(for: skill.name)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure.exists }
        do {
            try skill.markdown().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw Failure.unreadable
        }
    }

    /// Deletes only a file that parses as a taught skill with that name.
    @discardableResult
    func delete(named name: String) -> Bool {
        guard let skill = all().first(where: { AutomationText.fold($0.name) == AutomationText.fold(name) }) else { return false }
        let url = file(for: skill.name)
        guard let text = try? String(contentsOf: url, encoding: .utf8), TaughtSkill.parse(text) != nil else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }
}
