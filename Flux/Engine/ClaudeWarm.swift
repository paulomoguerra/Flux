import Foundation

/// Everything that decides how a Claude Code process behaves. Two equal launches are interchangeable,
/// so a process started ahead of time is only used when nothing about it has changed since.
struct ClaudeLaunch: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    let workspace: URL
    let environment: [String: String]

    /// With a message, it goes on the command line. Without one, the process waits for it on its input.
    static func arguments(message: String?, options: [String]) -> [String] {
        (message.map { ["-p", $0] } ?? ["-p", "--input-format", "stream-json"]) + options
    }
}

enum ClaudeWarmError: LocalizedError {
    /// Not one byte of the request left Flux, so sending it another way cannot repeat anything.
    case notDelivered
    /// Part of the request left Flux. It may have been acted on, so it is never sent again.
    case uncertain

    var errorDescription: String? {
        switch self {
        case .notDelivered: "Claude Code did not receive the request."
        case .uncertain: "Claude Code was interrupted while receiving the request. Flux did not repeat it."
        }
    }
}

/// One Claude Code process, started with its tools and signed in but without a request, which costs no
/// inference. It answers a single request and ends, so no conversation carries over to the next one.
final class ClaudeWarmProcess: @unchecked Sendable {
    private enum End: Hashable { case exit, output, errors }

    let launch: ClaudeLaunch
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()

    private let lock = NSLock()
    private var pending: Set<End> = [.exit, .output, .errors]
    private var outData = Data()
    private var errData = Data()
    private var lineBuffer = Data()
    private var onLine: (@Sendable (String) -> Void)?
    private var submitted = false
    private var timedOut = false
    private var result: ProcessResult?
    private var waiter: CheckedContinuation<ProcessResult, Never>?

    var isRunning: Bool { process.isRunning }
    var processID: Int32 { process.processIdentifier }

    init(_ launch: ClaudeLaunch) throws {
        self.launch = launch
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = launch.arguments
        process.environment = launch.environment
        process.currentDirectoryURL = launch.workspace
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A process that has died must fail the write, not end Flux.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        // These closures keep the object alive until the process has ended, and are dropped then.
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; self.ended(.output) } else { self.received(data) }
        }
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; self.ended(.errors) } else { self.lock.withLock { self.errData.append(data) } }
        }
        process.terminationHandler = { _ in
            self.ended(.exit)
            // A helper left behind can hold the pipes open. What it might still print is not worth waiting for.
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                self.output.fileHandleForReading.readabilityHandler = nil
                self.errors.fileHandleForReading.readabilityHandler = nil
                self.ended(.output)
                self.ended(.errors)
            }
        }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            throw error
        }
        // Only the child may hold the reading end, or writing to a dead process would wait forever.
        try? input.fileHandleForReading.close()
    }

    /// Sends the one request this process will ever get and waits for it to end.
    func submit(_ message: String, timeout: TimeInterval, onLine: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        let line = try Self.line(message)
        try Task.checkCancellation()
        let isFirst = lock.withLock { () -> Bool in
            guard !submitted else { return false }
            submitted = true
            self.onLine = onLine
            return true
        }
        guard isFirst else { throw ClaudeWarmError.notDelivered }

        return try await withTaskCancellationHandler {
            let timer = DispatchWorkItem { [weak self] in self?.expire() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
            defer { timer.cancel() }

            let sent = await deliver(line)
            guard sent == line.count else {
                terminate()
                try Task.checkCancellation()
                throw sent == 0 ? ClaudeWarmError.notDelivered : ClaudeWarmError.uncertain
            }
            let finished = await withCheckedContinuation { (continuation: CheckedContinuation<ProcessResult, Never>) in
                let ready = lock.withLock { () -> ProcessResult? in
                    if result == nil { waiter = continuation }
                    return result
                }
                if let ready { continuation.resume(returning: ready) }
            }
            try Task.checkCancellation()
            if lock.withLock({ timedOut }) { throw ProcessError.timedOut("Claude Code") }
            return finished
        } onCancel: {
            self.terminate()
        }
    }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if self.process.isRunning { kill(self.process.processIdentifier, SIGKILL) }
        }
    }

    static func line(_ message: String) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: [
            "type": "user",
            "message": ["role": "user", "content": [["type": "text", "text": message]]] as [String: Any],
        ] as [String: Any])
        data.append(0x0A)
        return data
    }

    /// Writes the request away from the main thread and closes the input, which tells Claude Code that
    /// nothing else is coming. Returns how many bytes left, because that decides whether a retry is safe.
    private func deliver(_ data: Data) async -> Int {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let handle = self.input.fileHandleForWriting
                let descriptor = handle.fileDescriptor
                var sent = 0
                data.withUnsafeBytes { bytes in
                    while sent < bytes.count {
                        // A large blocking write can report EPIPE after delivering a prefix.
                        // Keep each write atomic so zero bytes really does mean "safe to retry".
                        let count = write(descriptor, bytes.baseAddress! + sent, min(512, bytes.count - sent))
                        if count > 0 { sent += count } else if count < 0, errno == EINTR { continue } else { break }
                    }
                }
                try? handle.close()
                continuation.resume(returning: sent)
            }
        }
    }

    private func expire() {
        let expired = lock.withLock { () -> Bool in
            guard pending.contains(.exit) else { return false }
            timedOut = true
            return true
        }
        if expired { terminate() }
    }

    private func received(_ data: Data) {
        var lines: [String] = []
        let handler = lock.withLock { () -> (@Sendable (String) -> Void)? in
            // Anything printed before the request cannot be its answer.
            guard submitted else { return nil }
            outData.append(data)
            guard onLine != nil else { return nil }
            lineBuffer.append(data)
            while let newline = lineBuffer.firstIndex(of: 0x0A) {
                lines.append(String(decoding: lineBuffer[lineBuffer.startIndex..<newline], as: UTF8.self))
                lineBuffer.removeSubrange(lineBuffer.startIndex...newline)
            }
            return onLine
        }
        if let handler { lines.forEach(handler) }
    }

    private func ended(_ end: End) {
        lock.lock()
        pending.remove(end)
        guard pending.isEmpty, result == nil else { lock.unlock(); return }
        let finished = ProcessResult(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self))
        result = finished
        let waiting = waiter
        waiter = nil
        let last = lineBuffer.isEmpty ? nil : String(decoding: lineBuffer, as: UTF8.self)
        let handler = onLine
        lineBuffer.removeAll()
        onLine = nil
        lock.unlock()
        process.terminationHandler = nil
        if let last { handler?(last) }
        waiting?.resume(returning: finished)
    }
}

/// Keeps at most one Claude Code process ready for the next request.
@MainActor
final class ClaudeWarmer {
    private var idle: ClaudeWarmProcess?
    private var renewal: Task<Void, Never>?
    /// A process left waiting for hours would carry an old sign-in and an old version of the CLI.
    private let lifetime: Duration

    init(lifetime: Duration = .seconds(3600)) {
        self.lifetime = lifetime
    }

    var processID: Int32? { idle?.isRunning == true ? idle?.processID : nil }

    func holds(_ launch: ClaudeLaunch) -> Bool {
        idle?.isRunning == true && idle?.launch == launch
    }

    /// A failure to start leaves nothing ready, and the request then starts its own process as usual.
    func prepare(_ launch: ClaudeLaunch) {
        if holds(launch) { return }
        shutdown()
        guard let ready = try? ClaudeWarmProcess(launch) else { return }
        idle = ready
        renewal = Task { [weak self, lifetime] in
            do { try await Task.sleep(for: lifetime) } catch { return }
            // One that ended by itself is not replaced here, so a broken CLI is never started in a loop.
            guard let self, self.idle === ready, ready.isRunning else { return }
            self.shutdown()
            self.prepare(launch)
        }
    }

    /// Answers with the process that is ready, or returns nil when none could take the request.
    /// Nil is the only outcome after which the request may be sent another way: once any part of it
    /// has been delivered, the result or the error is final.
    func answer(_ message: String, launch: ClaudeLaunch, timeout: TimeInterval, onLine: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult? {
        guard holds(launch), let ready = idle else {
            shutdown()
            return nil
        }
        idle = nil
        renewal?.cancel()
        renewal = nil
        do {
            return try await ready.submit(message, timeout: timeout, onLine: onLine)
        } catch ClaudeWarmError.notDelivered {
            return nil
        }
    }

    /// Ends the process that is waiting. One already answering belongs to its turn and stops with it.
    func shutdown() {
        renewal?.cancel()
        renewal = nil
        idle?.terminate()
        idle = nil
    }
}

/// Claude Code reads the Flux tools once, when it starts. Started before the local bridge answers,
/// it would wait with no tools at all, so nothing is prepared until the bridge does.
enum ClaudeBridgeProbe {
    static func answers(_ config: URL, attempts: Int = 50) async -> Bool {
        for attempt in 0..<attempts {
            if attempt > 0 {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
            if await answersNow(config) { return true }
            if Task.isCancelled { return false }
        }
        return false
    }

    private static func answersNow(_ config: URL) async -> Bool {
        guard let data = try? Data(contentsOf: config),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = object["port"] as? Int, let token = object["token"] as? String,
              let url = URL(string: "http://127.0.0.1:\(port)/tools") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        request.setValue(token, forHTTPHeaderField: "x-flux-token")
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
