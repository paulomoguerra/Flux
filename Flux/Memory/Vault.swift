import Foundation

/// The folder where Flux keeps what it knows, as plain Markdown. It opens as a vault in Obsidian.
struct Vault {
    let root: URL

    var me: URL { root.appendingPathComponent("Me.md") }
    var soul: URL { root.appendingPathComponent("Soul.md") }
    var agents: URL { root.appendingPathComponent("Agents.md") }
    var activity: URL { root.appendingPathComponent("Activity.md") }
    var skills: URL { root.appendingPathComponent("Skills", isDirectory: true) }
    var journal: URL { root.appendingPathComponent("Journal", isDirectory: true) }
    var macNotes: URL { skills.appendingPathComponent("Mac.md") }

    func prepare() {
        let files = FileManager.default
        for folder in [root, skills, journal] {
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        writeIfMissing(root.appendingPathComponent("README.md"), Self.readme)
        writeIfMissing(macNotes, Self.macNotesSeed)
        writeIfMissing(soul, Soul.seed)
        writeIfMissing(agents, WorkRules.seed)
    }

    private func writeIfMissing(_ url: URL, _ text: String) {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func fileName(for app: String) -> String {
        let cleaned = app.map { "/\\:*?\"<>|".contains($0) ? " " : $0 }
        let name = String(cleaned).trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? "App" : name) + ".md"
    }

    private static let readme = """
    # Flux vault

    Everything Flux knows about you and about your Mac lives in this folder, as plain Markdown. It stays on the Mac, except for `Soul.md`, `Agents.md` and what you allow under Settings › Privacy › Cloud models.

    - [[Soul]]: how Flux talks. Yours to change; Flux never writes in it. It goes along with every request to Codex or Claude.
    - [[Agents]]: how Flux works: what to look at first, when to ask. Also yours, and it goes along in the same way.
    - [[Me]]: what Flux has learned about you. Delete any line you do not want it to keep.
    - [[Activity]]: which apps you have been using. Flux rewrites this file.
    - `Skills/`: how Flux operates each app. Write a file there to teach it something; yours win over the ones Flux comes with. `Skills/Mac.md` also holds general know-how, and `Skills/Learned/` is what Flux worked out by itself.
    - `Journal/`: one file per day with what you asked and what Flux answered.

    You can open this folder as a vault in Obsidian, or read the files in any editor.
    """

    private static let macNotesSeed = """
    # Mac

    General know-how Flux reads before every request. Add your own lines under Notes.

    ## Notes
    - This Mac's interface is in Portuguese. Menus are Arquivo, Editar, Visualizar, Janela, Ajuda.
    - App names here: Calculator is Calculadora, Notes is Notas, Calendar is Calendário, Reminders is Lembretes, Messages is Mensagens, Photos is Fotos, Music is Música, Maps is Mapas, System Settings is Ajustes do Sistema, TextEdit is Editor de Texto.
    - New document or window is cmd+n, new tab is cmd+t, close window is cmd+w, save is cmd+s, find is cmd+f, undo is cmd+z.
    - In Finder, go to a folder with the menu Ir, for example Ir > Downloads or Ir > Documentos.
    - To visit a site or search the web, use open_url instead of typing in the address bar.
    - After a shortcut opens a new window or a dialog, call find again before pressing anything.
    """
}
