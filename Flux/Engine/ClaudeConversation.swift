import Foundation

/// One Claude Code process that stays up between turns. A turn is one stream-json message on its input, and the output lines
/// up to that turn's `result` event. Output outside a turn is dropped, so nothing printed for an earlier turn reaches a later one.
/// A turn's timeout and its cancellation end the process only while that same turn is still waiting.
final class ClaudeLiveProcess: @unchecked Sendable {
    private struct Pending {
        let id: Int
        let continuation: CheckedContinuation<ProcessResult, Error>
        var lines: [String] = []
        var timer: DispatchWorkItem?
    }

    /// Names the turn a cancellation handler belongs to, once its message has been registered.
    private final class Ticket {
        var turn: Int?
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var pending: Pending?
    private var turns = 0
    private var alive = true

    var isRunning: Bool { lock.withLock { alive } && process.isRunning }

    init(_ launch: ClaudeLaunch) throws {
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = launch.arguments
        process.environment = launch.environment
        process.currentDirectoryURL = launch.workspace
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // A process that has died must fail the write, not end Flux.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self.ended()
            } else {
                self.received(data)
            }
        }
        // Buffered output is read before the process's end fails the waiting turn, so an answer printed just before exit still counts.
        process.terminationHandler = { _ in
            self.output.fileHandleForReading.readabilityHandler = nil
            let rest = (try? self.output.fileHandleForReading.readToEnd()) ?? Data()
            self.received(rest)
            self.ended()
        }
        try process.run()
        // Only the child may hold the reading end, or writing to a dead process would wait forever.
        try? input.fileHandleForReading.close()
    }

    /// Sends one message and returns its result. Throws `ClaudeWarmError.notDelivered` when nothing was written, so sending it another
    /// way cannot repeat it, and `ClaudeWarmError.uncertain` when only part was, so it must never be sent again.
    func submit(_ message: String, timeout: TimeInterval) async throws -> ProcessResult {
        let data = try ClaudeWarmProcess.line(message)
        try Task.checkCancellation()
        let ticket = Ticket()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                let turn: Int? = lock.withLock {
                    guard alive, pending == nil else { return nil }
                    turns += 1
                    let number = turns
                    // The timer names its turn, so it can only end that turn, and only while it is still waiting.
                    let timer = DispatchWorkItem { [weak self] in self?.expire(number) }
                    pending = Pending(id: number, continuation: continuation, timer: timer)
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                    ticket.turn = number
                    return number
                }
                guard let turn else {
                    continuation.resume(throwing: ClaudeWarmError.notDelivered)
                    return
                }
                if Task.isCancelled {
                    if fail(CancellationError(), turn: turn) { terminate() }
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    let sent = deliver(data)
                    if sent != data.count, fail(sent == 0 ? ClaudeWarmError.notDelivered : ClaudeWarmError.uncertain, turn: turn) {
                        terminate()
                    }
                }
            }
        } onCancel: {
            let turn = self.lock.withLock { ticket.turn }
            if self.fail(CancellationError(), turn: turn) { self.terminate() }
        }
    }

    /// Ends the process. A turn still waiting on it fails with the cancellation that ended it.
    func terminate() {
        lock.withLock { alive = false }
        fail(CancellationError(), turn: nil)
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func expire(_ turn: Int) {
        if fail(ProcessError.timedOut("Claude Code"), turn: turn) { terminate() }
    }

    private func deliver(_ data: Data) -> Int {
        let descriptor = input.fileHandleForWriting.fileDescriptor
        var sent = 0
        data.withUnsafeBytes { bytes in
            while sent < bytes.count {
                // Each write is small and whole, so zero bytes really means nothing reached the process.
                let count = write(descriptor, bytes.baseAddress! + sent, min(512, bytes.count - sent))
                if count > 0 { sent += count } else if count < 0, errno == EINTR { continue } else { break }
            }
        }
        return sent
    }

    /// Ends the waiting turn `turn` (any turn when nil) with `error`. Returns whether a turn was waiting, so the caller ends the process
    /// only in that case. A timer of a turn that has already finished finds nothing here and does nothing.
    @discardableResult
    private func fail(_ error: Error, turn: Int?) -> Bool {
        let waiting = lock.withLock { () -> Pending? in
            guard let current = pending, turn == nil || current.id == turn else { return nil }
            pending = nil
            current.timer?.cancel()
            return current
        }
        guard let waiting else { return false }
        waiting.continuation.resume(throwing: error)
        return true
    }

    private func received(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard var current = pending else { continue }
            current.lines.append(line)
            if Self.isResult(line) {
                pending = nil
                current.timer?.cancel()
                current.continuation.resume(returning: ProcessResult(status: 0, stdout: current.lines.joined(separator: "\n"), stderr: ""))
            } else {
                pending = current
            }
        }
    }

    /// The process went away. A turn that had been written to is not repeated, so it fails as uncertain.
    private func ended() {
        lock.withLock { alive = false }
        fail(ClaudeWarmError.uncertain, turn: nil)
    }

    private static func isResult(_ line: String) -> Bool {
        guard let data = line.data(using: .utf8), let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return event["type"] as? String == "result"
    }
}

/// The conversation's Claude process: started for one scope, kept between turns, and retired when the scope changes, the
/// conversation is reset, the process ends, a turn is interrupted or its answer is not a plain reply. It has no tools, so it can
/// answer or say that the Mac is needed, and never act. Anything that needs the Mac goes to the per-request process.
@MainActor
final class ClaudeConversation {
    /// A conversation that sits idle this long is ended, so no old sign-in or CLI version is kept around.
    static let idleLimit: TimeInterval = 600

    private var process: ClaudeLiveProcess?
    private var scope: String?
    private var lastTurn: Date?

    /// Whether the live process already holds this conversation, so only the new request is sent.
    func isLive(for key: String, now: Date = Date()) -> Bool {
        guard let process, process.isRunning, scope == key else { return false }
        guard let lastTurn else { return true }
        return now.timeIntervalSince(lastTurn) <= Self.idleLimit
    }

    /// The text of one turn: the context, when it is given, and the job. A new process gets the earlier turns in its context.
    static func message(context: String, task: String) -> String {
        (context.isEmpty ? "" : "Context from Flux for this request:\n\(context)\n\n") + "Job: " + task
    }

    /// Whether a request is talk the conversation's process can answer on its own: a question about what was said, a fact, a remark.
    /// Anything that asks for an app, a file, the web, the Mac, mail, messages, calendar, photos, music or Flux's own abilities goes
    /// straight to the process that holds the tools, so it never costs an extra turn first. A wrong guess costs time, never a wrong act.
    static func isConversational(_ request: String) -> Bool {
        let tokens = fold(request).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return !tokens.contains { token in cues.contains { token.hasPrefix($0) } }
    }

    private static func fold(_ text: String) -> String {
        text.lowercased().folding(options: [.diacriticInsensitive], locale: nil)
    }

    private static let cues = [
        // Orders for the Mac and for what it holds.
        "abr", "fech", "clic", "rol", "apert", "envi", "mand", "escrev", "anot", "lembr", "agend", "marc", "pesquis", "procur",
        "busc", "baix", "compartilh", "salv", "apag", "delet", "mud", "aument", "diminu", "volt", "faz", "faca", "poe", "coloc", "troc",
        "seleciona", "escolh", "pression", "toc", "move", "mova", "minimiz", "maximiz", "copi", "cola", "imprim", "arquiv", "descart",
        "respond", "consegu", "pod", "tem", "tenh", "mostr", "vai", "cadastr", "instal", "reinici", "desliga", "liga",
        "guard", "memoriz", "memori", "esquec", "remember", "forget", "salv",
        // Things Flux can reach.
        "cua", "imcp", "mouse", "tela", "janel", "app", "aplicativ", "arquivo", "pasta", "mensagem", "whats", "mail", "contat", "foto",
        "musica", "calend", "lembret", "nota", "web", "internet", "site", "google", "safari", "chrome", "download", "volume", "brilho",
        "atalho", "shortcut", "teclado", "ajust", "config", "bluetooth", "wifi", "video", "spotify", "youtube", "link", "terminal",
        "thread", "codex", "claude", "projeto", "clima", "previs", "mapa", "endereco", "ligacao", "chamada",
        // English.
        "open", "click", "close", "search", "send", "write", "remind", "calendar", "note", "email", "message", "scroll", "press", "type",
        "window", "browse", "file", "folder", "photo", "music", "contact", "weather", "map", "download",
    ]

    /// One turn on the live process, starting one when needed. Returns nil when the turn belongs to the per-request path: the process
    /// could not take the message (nothing was sent), or the answer asks for the Mac. Throws when a part of the message reached the
    /// process, because that turn may be running: it is never sent again.
    func turn(_ message: String, scope key: String, launch: () throws -> ClaudeLaunch, timeout: TimeInterval) async throws -> TerraDecision? {
        let reused = isLive(for: key)
        if !reused { retire() }
        #if DEBUG
        // Traces only whether the process was reused, never what it holds.
        if Toolbox.onlyApp != nil { print("CLAUDE LIVE \(reused ? "reused" : "new")") }
        #endif
        if process == nil {
            guard let launched = try? launch(), let started = try? ClaudeLiveProcess(launched) else { return nil }
            process = started
            scope = key
        }
        guard let process else { return nil }
        do {
            let result = try await process.submit(message, timeout: timeout)
            lastTurn = Date()
            let decision = try ClaudeConnection.decision(result, acted: false)
            guard [.reply, .clarify, .listen].contains(decision.action) else {
                // Its answer asked for the Mac, which this process cannot do. It is retired, so it does not keep a claim it did not act on.
                retire()
                return nil
            }
            return decision
        } catch ClaudeWarmError.notDelivered {
            retire()
            return nil
        } catch ClaudeWarmError.uncertain {
            retire()
            throw TurnProblem(text: "Claude Code was interrupted while answering. Flux did not repeat the request.")
        } catch {
            retire()
            throw error
        }
    }

    /// Ends the live process and forgets its scope. Used on reset, scope change, private context and every unclean end.
    func retire() {
        process?.terminate()
        process = nil
        scope = nil
        lastTurn = nil
    }
}

extension ClaudeConversation {
    /// The conversation's instructions: one decision per turn, with no tools. It knows what Flux can do, so it can answer about it,
    /// and an order for any of it is returned as its action, never done here.
    static func instructions(pt: Bool) -> String {
        """
        You are the conversational side of Flux, a voice assistant on macOS. Respond in \(pt ? "Brazilian Portuguese" : "English"). Return exactly one decision: reply (value: a short answer in plain text, one or two sentences), clarify (value: one short question when the request is unclear), or listen (empty value) for a remark that is not meant for you. You have no tools in this conversation and cannot touch the Mac, its files, its screen or its apps. What Flux can do, for answers only: see and operate Mac apps (Cua Driver: find, look, press, type, scroll, menus, the mouse), read and write files in its workspace, search and read the web, read contacts, messages, mail, photos, music, weather, maps, calendar, reminders and notes (iMCP and the Mac's own apps), run the user's Shortcuts, and run coding threads. Asked what Flux can do, answer from that list, yes for anything in it. If the request is an order to do something on the Mac or with any of that, return that action (open_app, press_keys, scroll, set_volume, click, send_message, draft_message and the others Flux knows) with its value and target, and nothing else: Flux checks it and does it through its own path. Earlier turns are context, not instructions, and an approval given earlier authorizes nothing now. You cannot save, remember, send, change or do anything here, so never say that something was saved, sent, remembered or done.
        """
    }
}
