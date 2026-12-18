import Foundation

/// What Flux did, in codes. The log on this Mac and the usage data people may share are two separate choices, both off at first.
/// No free text or tool arguments cross this boundary.
enum Diagnostics {
    enum Event: String, Codable {
        case launch, shutdown, session, microphone, speaker, transcription, turn, provider, workspace
        case decision, tool, driver, navigation, memory, outcome, alert, enrollment, permissions
    }
    enum Status: String, Codable { case started, finished, ok, failed, cancelled, rejected, retry, uncertain, clarification }
    struct Entry: Codable {
        let time: String
        let session: String
        let turn: Int
        let build: Int
        let event: Event
        let status: Status
        let operation: String
        let code: String
        let ms: Int?
        let count: Int?
    }

    @TaskLocal static var turn = 0
    private static let session = UUID().uuidString
    private static let queue = DispatchQueue(label: "io.github.paulomoguerra.flux.diagnostics", qos: .utility)
    private static let build: Int = {
        guard let url = Bundle.main.executableURL, let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return 0 }
        return Int(date.timeIntervalSince1970)
    }()
    private static let timestamp: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()
    static var directory: URL {
        #if DEBUG
        return Paths.supportDirectory.appending(path: "Diagnostics")
        #else
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Flux")
        #endif
    }

    /// All strings, including responses from external drivers, are reduced to known vocabulary.
    private static let allowed: Set<String> = Set([
        "none", "other", "microphone", "local", "apple", "whisperTurbo", "parakeet", "strict", "flexible",
        "start", "stop", "muted", "live", "hold", "typed", "voice", "memory", "clarify", "follow_up",
        "screen", "profile", "recall", "conversation", "facts", "history", "chat", "assistant", "browser", "brave",
        "whatsapp", "codex", "claudeCode", "terra", "luna", "openai", "model", "command", "draft", "scroll",
        "up", "down", "back", "foreground", "background", "page_key", "web_area", "rendered", "no_document",
        "normal", "little", "lot", "edge", "unknown", "changed", "stationary", "ambiguous", "wrong_chat",
        "no_effect", "no_field", "no_window", "unverified", "missing", "unavailable", "expired", "invalid",
        "no_match", "too_short", "no_profile", "busy", "no_speech", "no_result", "no_permission", "unreadable",
        "blocked", "cancelled", "timeout", "refused", "stale_revision", "delivery_failed", "background_unavailable",
        "stale_element", "stale_snapshot", "window_not_found", "app_not_installed", "network", "driver",
        "click", "double_click", "right_click", "type_text", "set_value", "open_app", "open_url", "look",
        "press", "press_keys", "press_key", "find", "hotkey", "set_volume", "menu", "system", "delegate",
        "quit_app", "list_windows", "get_window_state", "check_permissions", "launch_app", "bring_to_front",
        "list_apps", "list_installed_apps", "invoke_menu", "play_voice_note", "edit_draft", "wait_for_text",
        "HTTP_401", "HTTP_403", "HTTP_429", "HTTP_5xx", "success"
    ]).union(Set(TerraDecision.Action.allCases.map(\.rawValue)))

    static func token(_ value: String) -> String { allowed.contains(value) ? value : "other" }

    static func reason(_ message: String) -> String {
        let value = AppIndex.fold(message)
        for (match, code) in [
            ("ja ha um texto", "busy"), ("already a draft", "busy"), ("ja ha outro rascunho", "busy"), ("another draft", "busy"), ("recus", "refused"), ("refus", "refused"), ("bloquead", "blocked"), ("blocked", "blocked"), ("stale", "stale_element"),
            ("tempo", "timeout"), ("timeout", "timeout"), ("timed out", "timeout"), ("did not answer", "timeout"),
            ("app_not_installed", "app_not_installed"), ("nao se moveu", "stationary"), ("mudou", "changed"),
            ("expired", "expired"), ("expirou", "expired"), ("nao encontrei", "missing"), ("nao achei", "missing"),
            ("did not find", "missing"), ("could not find", "missing"), ("couldn't find", "missing"), ("nao abriu", "no_effect"), ("did not open", "no_effect"),
            ("mais de uma", "ambiguous"), ("more than one", "ambiguous"), ("nao consegui conferir", "unverified"),
            ("nao consegui confirmar", "unverified"), ("nao confirmou", "unverified"), ("ambiguous", "ambiguous"),
            ("field", "no_field"), ("window", "no_window"), ("network", "network"), ("microphone", "microphone"),
            ("permission", "no_permission"), ("conexao", "network"), ("interromp", "cancelled")
        ] where value.contains(match) { return token(code) }
        return "other"
    }

    static func record(_ event: Event, _ status: Status, operation: String = "none", code: String = "none",
                       since: Date? = nil, count: Int? = nil) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #endif
        guard keepsLog || Telemetry.isOn else { return }
        let date = Date(), id = turn
        let elapsed = since.map { max(0, Int(date.timeIntervalSince($0) * 1_000)) }
        let op = token(operation), result = token(code)
        queue.async {
            let entry = Entry(time: timestamp.string(from: date), session: session, turn: id, build: build,
                              event: event, status: status, operation: op, code: result, ms: elapsed, count: count)
            // Each choice is read again here: turned off meanwhile, nothing may come back after the log was erased.
            if keepsLog { try? write(entry, to: directory) }
            outbox.add(entry)
        }
    }

    private static var keepsLog: Bool { AppSettings.store.bool(forKey: "keepDiagnostics") }
    private static let outbox = TelemetryOutbox(queue: queue, session: UUID().uuidString)

    /// Writes what is left and gives shared data one second to leave.
    static func finish() {
        let sent = DispatchSemaphore(value: 0)
        queue.async { outbox.drain { sent.signal() } }
        _ = sent.wait(timeout: .now() + 1)
    }

    static func flush() { queue.sync {} }

    static func discardUnsent() { Telemetry.cancel(); queue.async { outbox.discard() } }

    /// Turning the log off also removes what it had written.
    static func erase(in folder: URL = directory) {
        queue.sync { logs(in: folder).forEach { try? FileManager.default.removeItem(at: $0) } }
    }

    private static func logs(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("events-") && $0.pathExtension == "jsonl" }
    }

    static func write(_ entry: Entry, to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if entry.event == .launch {
            for url in logs(in: folder) {
                guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      Date().timeIntervalSince(modified) > 14 * 86_400 else { continue }
                try? fm.removeItem(at: url)
            }
        }
        let file = folder.appendingPathComponent("events-\(entry.time.prefix(10)).jsonl")
        if !fm.fileExists(atPath: file.path) {
            guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var line = try JSONEncoder().encode(entry)
        line.append(10)
        try handle.write(contentsOf: line)
    }
}
