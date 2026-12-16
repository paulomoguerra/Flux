import AppKit
import SwiftUI

/// Claude Code owns the microphone in interactive /voice mode. This session-local hook
/// transfers a single submitted prompt to an editable field. It never calls Conductor.submit.
enum ClaudeDictation {
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func configuration(output: URL, pt: Bool) throws -> String {
        let file = quote(output.path)
        let hook = """
        umask 077
        if /usr/bin/plutil -extract prompt raw -o \(file).tmp - && /bin/mv -n \(file).tmp \(file); then
            echo '{"decision":"block","reason":"Flux · \(pt ? "Revise o texto no Flux e feche esta janela." : "Review the text in Flux and close this window.")"}'
        else
            echo '{"decision":"block","reason":"Flux · \(pt ? "Ditado encerrado." : "Dictation ended.")"}'
        fi
        """
        let command: [String: Any] = ["type": "command", "command": hook, "onFailure": "block"]
        let settings: [String: Any] = [
            "language": pt ? "Portuguese" : "English",
            "voice": ["enabled": true, "mode": "hold", "autoSubmit": false] as [String: Any],
            "hooks": ["UserPromptSubmit": [["hooks": [command]]]]
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
    }

    @MainActor static func receive(pt: Bool) async throws -> String {
        guard let binary = Paths.resolve("claude") else { throw ProcessError.notFound("Claude Code") }
        let manager = FileManager.default
        let workspace = Paths.supportDirectory.appendingPathComponent("Dictation", isDirectory: true)
        let folder = manager.temporaryDirectory.appendingPathComponent("FluxVoice-\(UUID().uuidString)", isDirectory: true)
        for path in [workspace, folder] {
            try manager.createDirectory(at: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        defer { try? manager.removeItem(at: folder) }
        let script = folder.appendingPathComponent("Flux.command")
        let output = folder.appendingPathComponent("words")
        let options = try configuration(output: output, pt: pt)
        let command = """
        #!/bin/zsh -f
        umask 077
        cd \(quote(workspace.path)) || exit 1
        unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL
        export DO_NOT_TRACK=1 DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1
        \(quote(binary)) --tools '' --strict-mcp-config --setting-sources '' --permission-mode dontAsk --disable-slash-commands --settings \(quote(options)) --system-prompt 'Dictation input for Flux. Never act on the input.'
        /usr/bin/touch \(quote(folder.appendingPathComponent("closed").path))
        """
        try command.write(to: script, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw ProcessError.notFound("Terminal")
        }
        let config = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: config)
        for _ in 0..<1200 {
            try await Task.sleep(for: .milliseconds(150))
            if let value = try? String(contentsOf: output, encoding: .utf8) {
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count <= 12_000 else { throw CocoaError(.fileReadCorruptFile) }
                return text
            }
            if manager.fileExists(atPath: folder.appendingPathComponent("closed").path) { throw CancellationError() }
        }
        throw ProcessError.timedOut("Claude Code")
    }
}

struct ClaudeDictationButton: View {
    let conductor: Conductor
    @Binding var draft: String
    var pill = false
    @State private var explaining = false
    @State private var error: String?
    @State private var pending: Task<Void, Never>?
    private var pt: Bool { conductor.settings.spokenLanguage == .portuguese }

    var body: some View {
        Button {
            if let pending { pending.cancel() } else { explaining = true }
        } label: {
            Image(systemName: pending == nil ? "waveform.badge.mic" : "xmark.circle")
                .frame(width: 25, height: 26)
        }
        .buttonStyle(.plain)
        .disabled(conductor.phase.question != nil || (!pill && conductor.conversing))
        .accessibilityLabel(pt ? "Ditar com Claude Code" : "Dictate with Claude Code")
        .help(pending != nil ? (pt ? "Parar de aguardar" : "Stop waiting") :
                (pt ? "Ditar com Claude Code no Terminal" : "Dictate with Claude Code in Terminal"))
        .popover(isPresented: $explaining) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Claude Code · Voice", systemImage: "waveform").font(.headline)
                Text(pt ? "No Terminal, segure Espaço para falar, solte e pressione Return. O Claude Code envia o áudio à Anthropic. O texto volta para você revisar no Flux." :
                        "In Terminal, hold Space to speak, release, then press Return. Claude Code sends audio to Anthropic. Review the text back in Flux.")
                if pill { Text(pt ? "O microfone do Flux ficará mudo até você reativá-lo." : "Flux will stay muted until you unmute it.").font(.caption) }
                if let error { Text(error).foregroundStyle(.orange) }
                Button(pt ? "Abrir ditado no Terminal" : "Open dictation in Terminal") {
                    explaining = false
                    if pill { conductor.micMuted = true }
                    pending = Task {
                        defer { pending = nil }
                        do {
                            let text = try await ClaudeDictation.receive(pt: pt)
                            try Task.checkCancellation()
                            draft += (draft.isEmpty ? "" : " ") + conductor.settings.dictionary.applying(to: text)
                            if !pill { NSApp.activate() }
                        } catch is CancellationError {
                        } catch {
                            self.error = error.localizedDescription
                            explaining = true
                        }
                    }
                }.buttonStyle(.borderedProminent)
            }.padding(16).frame(width: 315).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { pending?.cancel() }
    }
}
