import Foundation

/// `Memory.md`: the page that says what Flux keeps, where, and why. Flux writes only two places in it: the counts between its markers,
/// and the list of changes. The rest of the page is the person's to edit, and it is never touched.
enum Overview {
    static let countsStart = "<!-- counts:start -->"
    static let countsEnd = "<!-- counts:end -->"
    static let changesTitle = "## Changes"
    /// How many changes the page keeps. The oldest go first.
    static let kept = 60

    static func seed(pt: Bool) -> String { pt ? portuguese : english }

    static let portuguese = """
    # Memória

    O que o Flux guarda sobre você e o seu trabalho, em que arquivo, e por quê. São arquivos de texto: você pode ler, editar ou apagar qualquer linha.

    - [[Me]]: fatos sobre você.
    - [[Preferences]]: jeitos que você prefere.
    - [[Learnings]]: correções e lições. São dicas para escolher melhor. Nunca viram ordem.
    - `Projects/`: uma nota por projeto, usada quando o projeto está na frente ou quando você cita o nome dele.
    - `Skills/Learned/`: passos que deram certo. Só são repetidos depois de ensinados, de uma correção ou de dar certo duas vezes.
    - `Archive/`: o que foi guardado de lado com “zerar o que aprendi”. Nada é apagado sem aviso.

    Os arquivos ficam neste Mac. Com “Incluir memórias e conversa recente” ligado, o que se aplica a um pedido pode ir ao provedor de nuvem que você escolheu. Nada daqui autoriza enviar, apagar ou comprar: a memória só diz o que já aconteceu ou o que você gosta.

    <!-- counts:start -->
    <!-- counts:end -->

    ## Changes

    """

    static let english = """
    # Memory

    What Flux keeps about you and your work, in which file, and why. They are text files: you can read, edit or delete any line.

    - [[Me]]: facts about you.
    - [[Preferences]]: how you like things.
    - [[Learnings]]: corrections and lessons. They are hints for choosing better. They never become orders.
    - `Projects/`: one note per project, used when the project is in front or when you name it.
    - `Skills/Learned/`: steps that worked. They are repeated only after you taught them, after a correction, or after they worked twice.
    - `Archive/`: what was set aside with "reset what I learned". Nothing is deleted without notice.

    The files stay on this Mac. With "Include memories and recent conversation" on, what applies to a request can be sent to the cloud provider you chose. Nothing here authorizes sending, deleting or buying: memory only says what happened or what you like.

    <!-- counts:start -->
    <!-- counts:end -->

    ## Changes

    """

    /// Replaces the counts between the markers and adds `change` at the top of the list. Anything else in the file is kept byte for byte:
    /// the page is only appended to, never trimmed. Returns false when the page could not be written.
    @discardableResult
    static func update(_ file: URL, pt: Bool, counts: [String], change: String?) -> Bool {
        var text = (try? String(contentsOf: file, encoding: .utf8)) ?? seed(pt: pt)
        let block = ([countsStart] + counts + [countsEnd]).joined(separator: "\n")
        if let start = text.range(of: countsStart), let end = text.range(of: countsEnd, range: start.lowerBound..<text.endIndex) {
            text.replaceSubrange(start.lowerBound..<end.upperBound, with: block)
        } else {
            if !text.hasSuffix("\n") { text += "\n" }
            text += "\n" + block + "\n"
        }
        var lines = text.components(separatedBy: "\n")
        if !lines.contains(changesTitle) { lines += ["", changesTitle, ""] }
        guard let title = lines.firstIndex(of: changesTitle) else { return false }
        if let change { lines.insert("- " + change, at: title + 1) }
        // The list ends at the next heading. Only the lines Flux wrote are counted and trimmed; a line the person added is kept.
        var bullets: [Int] = []
        var index = title + 1
        while index < lines.count, !lines[index].hasPrefix("## ") {
            if isChange(lines[index]) { bullets.append(index) }
            index += 1
        }
        for position in bullets.dropFirst(kept).reversed() { lines.remove(at: position) }
        return write(lines.joined(separator: "\n"), to: file)
    }

    /// Removes the changes Flux wrote that name any of `texts`. Called when those notes are forgotten, so the page no longer quotes them.
    /// Lines the person wrote in the list are never touched.
    @discardableResult
    static func scrub(_ file: URL, texts: [String]) -> Bool {
        guard !texts.isEmpty, let existing = try? String(contentsOf: file, encoding: .utf8) else { return true }
        let quoted = texts.map(NoteLine.oneLine).filter { !$0.isEmpty }
        let lines = existing.components(separatedBy: "\n").filter { line in
            !(isChange(line) && quoted.contains { line.contains($0) })
        }
        return write(lines.joined(separator: "\n"), to: file)
    }

    /// Clears the changes Flux wrote and leaves one line saying what was cleared. Used when everything is forgotten on request.
    /// The person's own lines in the list stay. Returns false when the page could not be written.
    @discardableResult
    static func clearChanges(_ file: URL, pt: Bool, line: String) -> Bool {
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? seed(pt: pt)).components(separatedBy: "\n")
        if !lines.contains(changesTitle) { lines += ["", changesTitle] }
        guard let title = lines.firstIndex(of: changesTitle) else { return false }
        var kept = lines.enumerated().filter { !isChange($0.element) || $0.offset < title }.map(\.element)
        if let again = kept.firstIndex(of: changesTitle) { kept.insert("- " + line, at: again + 1) }
        return write(kept.joined(separator: "\n"), to: file)
    }

    /// A line Flux wrote in the list: a stamp, the middle dot, then the change.
    static func isChange(_ line: String) -> Bool {
        line.range(of: #"^- \d{4}-\d{2}-\d{2} \d{2}:\d{2} · "#, options: .regularExpression) != nil
    }

    static func stamp(_ date: Date) -> String {
        stampFormatter.string(from: date)
    }

    private static func write(_ text: String, to file: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}
