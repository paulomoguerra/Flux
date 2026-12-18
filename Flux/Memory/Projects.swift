import Foundation

/// A project is one file in `Projects/`: its name, the apps and words that point to it, and what is known about it. Its notes are used
/// only while the project is in front, or when the request names it or shares words with it.
struct ProjectFile: Equatable {
    let name: String
    let file: URL
    var apps: [String] = []
    /// Words that name the project. Defaults to its name when the file lists none.
    var terms: [String] = []

    /// Whether the project is what the request is about: an app of the project is in front, or a word of the window or of the request
    /// names it. The word "Flux" never counts, since it is the name of the assistant itself.
    func isActive(app: String?, window: String?, query: String) -> Bool {
        let tokens = Set(MemoryGuard.words((window ?? "") + " " + query)).subtracting(["flux"])
        let named = terms.contains { term in
            let parts = MemoryGuard.words(term)
            return !parts.isEmpty && parts.allSatisfy { tokens.contains($0) }
        }
        if named { return true }
        guard let app else { return false }
        let wanted = MemoryGuard.words(app)
        return !wanted.isEmpty && apps.contains { MemoryGuard.words($0) == wanted }
    }
}

/// The project files in one folder of the vault. A file is read or written only when it is a plain file inside the vault: a link is
/// skipped, and a name that could leave the folder is refused.
struct ProjectBook {
    let folder: URL
    /// The vault folder. Every project file must resolve inside it.
    let root: URL

    init(folder: URL, root: URL? = nil) {
        self.folder = folder
        self.root = root ?? folder
    }

    func list() -> [ProjectFile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" && isUsable($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map(Self.read)
    }

    func named(_ name: String) -> ProjectFile? {
        let wanted = MemoryGuard.fold(name).trimmingCharacters(in: .whitespaces)
        return list().first { MemoryGuard.fold($0.name).trimmingCharacters(in: .whitespaces) == wanted }
    }

    /// The file for a project name, or nil when the name could not be a plain file name, or when the file would not be usable.
    func file(for name: String) -> URL? {
        guard let safe = Self.safeName(name) else { return nil }
        let url = folder.appendingPathComponent(safe + ".md")
        return isUsable(url) ? url : nil
    }

    /// A name made only of letters, digits, spaces, hyphens and underscores, starting with a letter or a digit. Nil for anything else, so a
    /// name can never carry a separator or a leading dot into a path.
    static func safeName(_ raw: String) -> String? {
        let name = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard (1...40).contains(name.count),
              name.range(of: #"^[\p{L}\p{N}][\p{L}\p{N} _-]*$"#, options: .regularExpression) != nil else { return nil }
        return name
    }

    /// Whether a file may be read and written here: not a link, a plain file when it exists, and inside the vault once links are resolved.
    func isUsable(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        if values?.isSymbolicLink == true { return false }
        if FileManager.default.fileExists(atPath: url.path), values?.isRegularFile != true { return false }
        let inside = url.resolvingSymlinksInPath().path
        let boundary = root.resolvingSymlinksInPath().path + "/"
        return inside.hasPrefix(boundary)
    }

    /// What a new project file starts with. Its header lines are not notes, so they are kept as they are.
    static func seed(for name: String, pt: Bool) -> String {
        let terms = pt ? "Termos:" : "Terms:"
        let about = pt
            ? "Notas sobre este projeto. Entram na conversa quando um dos Apps estiver na frente, ou quando você citar um dos Termos."
            : "Notes about this project. They join the conversation when one of the Apps is in front, or when you name one of the Terms."
        return "# \(name)\n\n\(about)\n\nApps:\n\(terms) \(name.lowercased())\n\n"
    }

    static func read(_ file: URL) -> ProjectFile {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        var name = file.deletingPathExtension().lastPathComponent
        var apps: [String] = []
        var terms: [String] = []
        var named = false
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if !named, line.hasPrefix("# ") {
                name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                named = true
            } else if let value = field(line, ["Apps:", "App:", "Aplicativos:"]) {
                apps = list(value)
            } else if let value = field(line, ["Termos:", "Terms:", "Aliases:"]) {
                terms = list(value)
            }
        }
        if terms.isEmpty { terms = [name] }
        return ProjectFile(name: name, file: file, apps: apps, terms: terms)
    }

    private static func field(_ line: String, _ keys: [String]) -> String? {
        for key in keys where line.lowercased().hasPrefix(key.lowercased()) {
            return String(line.dropFirst(key.count))
        }
        return nil
    }

    private static func list(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
