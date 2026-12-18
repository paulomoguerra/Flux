import Foundation

/// One line the vault keeps about the person or their work: a fact, a preference, a lesson or a project note. In the file it is a plain
/// Markdown bullet. Its date, where it came from and whether it is still used travel in an HTML comment, so the file reads well in any
/// editor and a comment Flux does not know is ignored.
struct Note: Identifiable, Equatable {
    /// Where it came from. `said`: the person asked Flux to keep it. `model`: Flux read it in a conversation and was not sure.
    /// `taught`: the person asked Flux to learn it. `corrected`: the person said the last answer was wrong and what is right.
    /// `verified`: a changed method that worked after a failure.
    enum Source: String, Equatable { case said, model, taught, corrected, verified }
    enum Confidence: String, Equatable { case high, medium, low }
    enum Scope: Equatable {
        case everywhere
        case app(String)
        case project(String)
    }
    /// `superseded`: a newer line about the same thing replaced it. `archived`: it is past the limit of active lines. `conflict`: a new
    /// line that disagrees with a line the person wrote by hand; it waits, unused, and the hand line keeps its priority. None of these is
    /// used, and none is deleted by Flux: they stay in the file for the person to read or to remove.
    enum State: String, Equatable { case active, superseded, archived, conflict }

    let id = UUID()
    var text: String
    var date: String
    var source: Source = .said
    var confidence: Confidence = .high
    var scope: Scope = .everywhere
    var state: State = .active
    /// Plain words for the person: what replaced the line, or why it was archived.
    var note: String = ""
    /// True for a line the person wrote by hand: no comment, or a comment with words Flux does not know. Flux never supersedes or
    /// archives such a line; it only reports a conflict next to it.
    var manual: Bool = false

    /// Equal when they say the same thing. `manual` is how the line was found in its file, not part of what it says, so it is left out.
    static func == (a: Note, b: Note) -> Bool {
        a.text == b.text && a.date == b.date && a.source == b.source && a.confidence == b.confidence
            && a.scope == b.scope && a.state == b.state && a.note == b.note
    }
}

/// Why a memory change did not happen as asked, or what it could not do. It names files, never the text of a note, so it can be shown
/// or logged without leaking what the person wrote.
enum MemoryError: Error, Equatable {
    /// The file is a symbolic link, so nothing was written.
    case linkRefused(file: String)
    /// The file changed on disk since it was read, so nothing was written over it.
    case changedOnDisk(file: String)
    /// The write to disk failed, so nothing changed in the file.
    case writeFailed(file: String)
    /// The new line was kept but is not used, because it conflicts with a line the person wrote by hand, which keeps its priority.
    case conflict(file: String)
    /// Some files changed and some did not. `removed` counts what did change.
    case partial(removed: Int, failed: [String])
    /// The data was saved, but the Memory.md page could not be updated.
    case pageNotUpdated(file: String)

    /// The file the problem is about, or nil when it is about several files.
    var file: String? {
        switch self {
        case .linkRefused(let file), .changedOnDisk(let file), .writeFailed(let file), .conflict(let file), .pageNotUpdated(let file):
            return file
        case .partial:
            return nil
        }
    }

    /// A short sentence for the person, in Portuguese or English. It contains file names only.
    func message(pt: Bool) -> String {
        switch self {
        case .linkRefused(let file):
            return pt ? "\(file) é um atalho; não gravei nele." : "\(file) is a link; nothing was written to it."
        case .changedOnDisk(let file):
            return pt ? "\(file) mudou enquanto eu trabalhava; não gravei por cima." : "\(file) changed meanwhile; nothing was written over it."
        case .writeFailed(let file):
            return pt ? "não consegui gravar \(file); nada mudou." : "could not write \(file); nothing changed."
        case .conflict(let file):
            return pt ? "nova linha guardada sem uso; sua linha em \(file) foi mantida."
                : "new line kept but not used; your line in \(file) was kept."
        case .partial(let removed, let failed):
            let names = failed.joined(separator: ", ")
            return pt ? "\(removed) feito(s); falhou em \(names); nada desses mudou." : "\(removed) done; failed in \(names); nothing there changed."
        case .pageNotUpdated(let file):
            return pt ? "\(file) não foi atualizado; os dados foram salvos." : "\(file) not updated; the data was saved."
        }
    }
}

/// The name the rest of Flux uses for a note about the person.
typealias Fact = Note

/// The one-line form of a note. Reading and writing it give the same result every time, so an unchanged line is written back as it was.
enum NoteLine {
    static func parse(_ line: String) -> Note? {
        var body = line.trimmingCharacters(in: .whitespaces)
        guard body.hasPrefix("- ") else { return nil }
        body.removeFirst(2)
        var meta = ""
        if let comment = body.range(of: #"\s*<!--.*-->\s*$"#, options: .regularExpression) {
            meta = String(body[comment]).replacingOccurrences(of: #"^\s*<!--|-->\s*$"#, with: "", options: .regularExpression)
            body.removeSubrange(comment)
        }
        let text = body.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        var note = Note(text: text, date: "")
        let parts = meta.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // A line is Flux's only when its comment holds nothing but words Flux writes. No comment, or a word of the person's, makes it theirs.
        note.manual = parts.isEmpty || parts.contains { !isKnown($0) }
        for (index, part) in meta.components(separatedBy: "·").enumerated() {
            let item = part.trimmingCharacters(in: .whitespaces)
            if index == 0, item.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                note.date = item
                continue
            }
            guard let equals = item.firstIndex(of: "=") else { continue }
            let key = item[..<equals].trimmingCharacters(in: .whitespaces)
            let value = item[item.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "source": note.source = Note.Source(rawValue: value) ?? note.source
            case "confidence": note.confidence = Note.Confidence(rawValue: value) ?? note.confidence
            case "state": note.state = Note.State(rawValue: value) ?? note.state
            case "scope":
                if value.hasPrefix("app:") { note.scope = .app(String(value.dropFirst(4))) }
                if value.hasPrefix("project:") { note.scope = .project(String(value.dropFirst(8))) }
            case "note": note.note = value
            default: continue
            }
        }
        return note
    }

    /// Plain notes keep the old shape, `- text <!-- date -->`. When a line is replaced, the comment keeps every token Flux does not know and
    /// the text stays as the person wrote it, so an edit made by Flux never erases what it did not understand.
    static func render(_ note: Note, replacing old: String? = nil) -> String {
        let previous = old.flatMap { split($0) }
        let text = previous.map { $0.text == note.text ? $0.text : oneLine(note.text) } ?? oneLine(note.text)
        var parts: [String] = []
        if !note.date.isEmpty { parts.append(note.date) }
        parts += (previous?.tokens ?? []).filter { !isKnown($0) }
        if note.source != .said { parts.append("source=\(note.source.rawValue)") }
        if note.confidence != .high { parts.append("confidence=\(note.confidence.rawValue)") }
        switch note.scope {
        case .everywhere: break
        case .app(let name): parts.append("scope=app:" + inComment(name))
        case .project(let name): parts.append("scope=project:" + inComment(name))
        }
        if note.state != .active { parts.append("state=\(note.state.rawValue)") }
        let why = inComment(note.note)
        if !why.isEmpty { parts.append("note=" + why) }
        guard !parts.isEmpty else { return "- \(text)" }
        return "- \(text) <!-- \(parts.joined(separator: " · ")) -->"
    }

    /// The text and the comment tokens of a bullet line, or nil when it is not one.
    private static func split(_ line: String) -> (text: String, tokens: [String])? {
        var body = line.trimmingCharacters(in: .whitespaces)
        guard body.hasPrefix("- ") else { return nil }
        body.removeFirst(2)
        var meta = ""
        if let comment = body.range(of: #"\s*<!--.*-->\s*$"#, options: .regularExpression) {
            meta = String(body[comment]).replacingOccurrences(of: #"^\s*<!--|-->\s*$"#, with: "", options: .regularExpression)
            body.removeSubrange(comment)
        }
        let tokens = meta.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (body.trimmingCharacters(in: .whitespaces), tokens)
    }

    /// The tokens Flux writes itself: the date, and the keys it reads. Anything else in a comment belongs to the person.
    private static func isKnown(_ token: String) -> Bool {
        if token.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return true }
        let key = token.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return ["source", "confidence", "scope", "state", "note"].contains(key)
    }

    /// One line, without the characters that would end a comment or a bullet early.
    static func oneLine(_ value: String) -> String {
        value.replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func inComment(_ value: String) -> String {
        String(oneLine(value).replacingOccurrences(of: "·", with: "-").prefix(120))
    }
}

/// A Markdown file of notes. Flux changes only the lines that are notes and keeps every other line exactly as it was written, so a
/// heading, a paragraph or a line the person added by hand is never lost. A save is refused when the file changed since it was read,
/// and when the file is a symbolic link, so nothing written by hand is overwritten and nothing is written outside the vault.
struct NoteFile {
    enum Row: Equatable {
        case text(String)
        case note(Note, raw: String)

        var line: String {
            switch self {
            case .text(let text): return text
            case .note(_, let raw): return raw
            }
        }

        var note: Note? {
            if case .note(let note, _) = self { return note }
            return nil
        }
    }

    let file: URL
    private(set) var rows: [Row]
    /// What the file held when it was read; nil when there was no file.
    private var original: String?

    /// The file as it is now, or `seed` when there is no file yet.
    init(file: URL, seed: String) {
        self.file = file
        original = try? String(contentsOf: file, encoding: .utf8)
        let text = original ?? seed
        rows = text.components(separatedBy: "\n").map { line in
            NoteLine.parse(line).map { Row.note($0, raw: line) } ?? .text(line)
        }
    }

    var notes: [Note] { rows.compactMap(\.note) }

    var text: String { rows.map(\.line).joined(separator: "\n") }

    /// Adds the note after the last note, or after the last line of text when there is none yet.
    mutating func append(_ note: Note) {
        let row = Row.note(note, raw: NoteLine.render(note))
        if let last = rows.lastIndex(where: { $0.note != nil }) {
            rows.insert(row, at: last + 1)
        } else if let content = rows.lastIndex(where: { !$0.line.trimmingCharacters(in: .whitespaces).isEmpty }) {
            rows.insert(row, at: content + 1)
        } else {
            rows.append(row)
        }
    }

    mutating func replace(_ note: Note) {
        guard let index = index(of: note.id), case .note(_, let raw) = rows[index] else { return }
        rows[index] = .note(note, raw: NoteLine.render(note, replacing: raw))
    }

    mutating func remove(id: UUID) {
        guard let index = index(of: id) else { return }
        rows.remove(at: index)
    }

    private func index(of id: UUID) -> Int? {
        rows.firstIndex { $0.note?.id == id }
    }

    /// Writes the file atomically. Returns nil when it was written. Otherwise nothing was written, and the reason names the file only.
    mutating func commit() -> MemoryError? {
        let name = file.lastPathComponent
        let link = try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
        guard link != true else { return .linkRefused(file: name) }
        guard (try? String(contentsOf: file, encoding: .utf8)) == original else { return .changedOnDisk(file: name) }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            original = text
            return nil
        } catch {
            return .writeFailed(file: name)
        }
    }
}
