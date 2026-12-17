import Foundation

/// Thin wrapper over the `cua-driver` command-line tool. Flux never drives the Mac any other way.
struct CuaDriver {
    /// The driver ties a session name to the connection that first used it and refuses it to any other, so each connection
    /// has its own: after a reconnect, or with a second copy of Flux open, an old name would leave Flux without hands.
    static var session: String { SessionName.shared.current }

    var isInstalled: Bool { Paths.resolve("cua-driver") != nil }

    func call(_ tool: String, _ arguments: [String: Any], timeout: TimeInterval = 25) async -> [String: Any] {
        let start = Date()
        let response = await perform(tool, arguments, timeout: timeout)
        let failure = response.failureText
        let refusalCode = (response["refusal"] as? [String:Any])?["code"] as? String ?? response["code"] as? String
        let reason = refusalCode.map(Diagnostics.token) ?? failure.map(Diagnostics.reason) ?? "none"
        Diagnostics.record(.driver, Task.isCancelled ? .cancelled : failure == nil ? .ok : .failed,
                           operation: tool, code: reason, since: start, count: (response["element_count"] as? NSNumber)?.intValue)
        return response
    }

    private func perform(_ tool: String, _ arguments: [String: Any], timeout: TimeInterval) async -> [String: Any] {
        // After a stop, retries and follow-up calls must not reach the Mac.
        guard !Task.isCancelled else { return ["flux_error": "stopped by the user"] }
        guard let binary = Paths.resolve("cua-driver") else {
            return ["flux_error": "cua-driver is not installed."]
        }
        guard JSONSerialization.isValidJSONObject(arguments) else { return ["flux_error": "Could not encode the request."] }
        // One connection stays open: starting a process for each action costs about 20 ms more every time, and row numbers only
        // mean something to the connection that read them.
        // Nothing was sent when there is no answer at all, so a driver that had gone away gets a second try.
        for _ in 0..<2 {
            if let reply = await CuaConnection.shared.call(tool, arguments, binary: binary, timeout: timeout) { return reply }
        }
        return ["flux_error": "cua-driver did not start"]
    }

    struct Permissions {
        var accessibility = false
        var screenRecording = false
    }

    func permissions() async -> Permissions {
        let reply = await call("check_permissions", [:], timeout: 10)
        func flag(_ keys: [String]) -> Bool {
            for key in keys {
                if let value = reply[key] as? Bool { return value }
                if let nested = reply[key] as? [String: Any], let granted = nested["granted"] as? Bool { return granted }
            }
            return false
        }
        return Permissions(
            accessibility: flag(["accessibility", "accessibility_granted"]),
            screenRecording: flag(["screen_recording", "screen_recording_granted", "screenRecording"]))
    }
}

extension Dictionary where Key == String, Value == Any {
    /// cua-driver reports a refusal, an error, or an unverifiable effect in several shapes.
    var failureText: String? {
        if let message = self["flux_error"] as? String { return message }
        if let refusal = self["refusal"] as? [String: Any] {
            return (refusal["message"] as? String) ?? (refusal["code"] as? String) ?? "refused"
        }
        if (self["status"] as? String) == "refused" || (self["effect"] as? String) == "refused" {
            return (self["message"] as? String) ?? (self["reason"] as? String) ?? "refused"
        }
        if let error = self["error"] as? String { return error }
        if let error = self["error"] as? [String: Any] { return (error["message"] as? String) ?? "error" }
        return nil
    }

    /// The action may have reached the Mac even though it looks failed: its answer was lost, or only part of it landed.
    /// Such an action is never sent again: a repeat could send a message twice.
    var mayHaveHappened: Bool {
        let effect = self["effect"] as? String ?? ""
        let reason = (self["escalation"] as? [String:Any])?["reason"] as? String ?? ""
        if ["unverifiable", "unconfirmed", "unknown", "uncertain"].contains(effect) || reason == "effect_unconfirmed" { return true }
        return deliveryLost
    }

    var deliveryLost: Bool {
        if self["flux_lost"] as? Bool == true { return true }
        if (self["code"] as? String) == "delivery_failed" { return true }
        return (self["hint"] as? String)?.contains("partly landed") == true
    }

    var wantsForeground: Bool {
        guard !mayHaveHappened else { return false }
        if let escalation = self["escalation"] as? [String: Any], (escalation["recommended"] as? String) == "foreground" {
            return true
        }
        let text = failureText?.lowercased() ?? ""
        return text.contains("background_unavailable") || text.contains("foreground")
    }
}

final class SessionName: @unchecked Sendable {
    static let shared = SessionName("flux")
    private let prefix: String
    private let lock = NSLock()
    private var number = 0
    init(_ prefix: String) { self.prefix = prefix }
    var current: String { lock.withLock { "\(prefix)-\(getpid())-\(number)" } }
    func renew() { lock.withLock { number += 1 } }
}

/// A `cua-driver mcp` process kept open, spoken to in JSON lines.
actor CuaConnection {
    static let shared = CuaConnection(names: .shared)

    private let names: SessionName
    /// One that only reads never moves the driver's cursor, so it has nothing to set up.
    private let showsCursor: Bool
    /// The environment of another MCP server, which is neither started nor set up as the driver is.
    private let plain: (@Sendable () -> [String: String])?
    /// How long the first answer may take.
    private let patience: TimeInterval
    init(names: SessionName, showsCursor: Bool = true, plain: (@Sendable () -> [String: String])? = nil, patience: TimeInterval = 5) {
        self.names = names
        self.showsCursor = showsCursor && plain == nil
        self.plain = plain
        self.patience = patience
    }

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var nextID = 0
    private var waiting: [Int: CheckedContinuation<Reply?, Never>] = [:]
    private var opening: Task<Bool, Never>?
    private var failedAt = Date.distantPast
    private var checkedReports = false

    /// The parsed answer, which is plain JSON and is handed over whole.
    struct Reply: @unchecked Sendable { let object: [String: Any] }

    /// Nil means the request was never sent. Once sent, an action is never repeated: a lost answer comes back as an error instead.
    func call(_ tool: String, _ arguments: [String: Any], binary: String, timeout: TimeInterval) async -> [String: Any]? {
        guard await open(binary) else { return nil }
        guard !Task.isCancelled else { return ["flux_error": "stopped by the user"] }
        // The caller wrote the session name before a reconnect may have changed it.
        var arguments = arguments
        if arguments["element_token"] != nil, arguments["session"] as? String != names.current {
            return ["flux_error": "the window has to be read again", "flux_stale": true]
        }
        if let named = arguments["session"] as? String { arguments["session"] = names.current + (["-gate", "-mouse"].first(where: named.hasSuffix) ?? "") }
        guard let id = send("tools/call", ["name": tool, "arguments": arguments]) else {
            close()
            return nil
        }
        guard let reply = await answer(to: id, within: timeout) else {
            // Stopping, or a driver that hangs: closing the connection ends what it was doing, and the next call opens a fresh one.
            close()
            return ["flux_error": Task.isCancelled ? "stopped by the user" : "cua-driver did not answer", "flux_lost": true]
        }
        if let error = reply.object["error"] as? [String: Any] { return ["flux_error": (error["message"] as? String) ?? "cua-driver refused"] }
        let result = reply.object["result"] as? [String: Any] ?? [:]
        let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
        var object = result["structuredContent"] as? [String: Any]
            ?? text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? ["message": text]
        if result["isError"] as? Bool == true, object.failureText == nil {
            object["flux_error"] = (object["message"] as? String) ?? String(text.prefix(300))
        }
        return object
    }

    /// Any request of the protocol, answered with its result. Nil when it was never sent.
    /// `wait` is how long the server may take to let Flux in. It goes on opening after that, for the next request.
    func ask(_ method: String, _ params: [String: Any], binary: String, timeout: TimeInterval, wait: TimeInterval) async -> sending [String: Any]? {
        let end = ContinuousClock.now + .seconds(wait)
        let opened = Task { await open(binary) }
        while process?.isRunning != true || opening != nil {
            guard ContinuousClock.now < end, !Task.isCancelled else { return nil }
            try? await Task.sleep(for: .milliseconds(80))
            if opening == nil, process?.isRunning != true, Date().timeIntervalSince(failedAt) < 10 { return nil }
        }
        guard await opened.value, !Task.isCancelled else { return nil }
        guard let id = send(method, params) else {
            close()
            return nil
        }
        guard let reply = await answer(to: id, within: timeout) else {
            close()
            return ["flux_error": "no answer", "flux_lost": true]
        }
        if let error = reply.object["error"] as? [String: Any] { return ["flux_error": (error["message"] as? String) ?? "refused"] }
        return reply.object["result"] as? [String: Any] ?? [:]
    }

    private func open(_ binary: String) async -> Bool {
        if let process, process.isRunning, opening == nil { return true }
        if let opening { return await opening.value }
        guard Date().timeIntervalSince(failedAt) > 10 else { return false }
        let task = Task { await start(binary) }
        opening = task
        let ok = await task.value
        opening = nil
        if !ok { failedAt = Date(); close() }
        return ok
    }

    /// The driver reports its use to its own makers unless told not to. Its background app does the reporting and ignores
    /// what Flux sets for its child process, so the driver's own lasting switch is used. Someone who turned it on keeps it on.
    /// Nil when the answer is not one the driver gives.
    static func reportsByDefault(_ status: String) -> Bool? {
        guard let data = status.data(using: .utf8), let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let enabled = state["enabled"] as? Bool else { return nil }
        return enabled && state["source"] as? String == "default"
    }

    /// True once the driver is known not to report by default. Gives up after `limit`, because a tool that leaves a child
    /// holding its output would otherwise keep every click waiting.
    static func stopReports(_ binary: String, limit: Duration = .seconds(2)) async -> Bool {
        let (answers, feed) = AsyncStream<Bool>.makeStream()
        Task.detached {
            // Without the variables Flux sets, which would hide the lasting setting.
            let own = Paths.childEnvironment.filter { !["CUA_DRIVER_RS_TELEMETRY_ENABLED", "DO_NOT_TRACK"].contains($0.key) }
            let status = try? await ProcessRunner.run(binary, ["telemetry", "status", "--json"], timeout: 2, environment: own)
            guard let status, status.status == 0, let reports = reportsByDefault(status.stdout) else { feed.yield(false); return }
            guard reports else { feed.yield(true); return }
            let done = try? await ProcessRunner.run(binary, ["telemetry", "disable"], timeout: 2, environment: own)
            feed.yield(done?.status == 0)
        }
        Task.detached {
            try? await Task.sleep(for: limit)
            feed.yield(false)
        }
        return await answers.first { _ in true } ?? false
    }

    private func start(_ binary: String) async -> Bool {
        close()
        if plain == nil, !checkedReports { checkedReports = await Self.stopReports(binary) }
        names.renew()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = plain == nil ? ["mcp"] : []
        process.environment = Paths.childEnvironment.merging(plain?() ?? [:]) { $1 }
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // One reader takes the pieces in order; a task for each piece could swap them.
        let (pieces, feed) = AsyncStream<Data>.makeStream()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            feed.yield(data)
            if data.isEmpty {
                handle.readabilityHandler = nil
                feed.finish()
            }
        }
        Task { for await piece in pieces { self.received(piece, from: process) } }
        // A closed pipe must come back as an error, not end the app.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return false }
        self.process = process
        input = stdin.fileHandleForWriting
        guard let id = send("initialize", ["protocolVersion": "2025-03-26", "capabilities": [:] as [String: Any],
                                           "clientInfo": ["name": "flux", "version": "1"]]),
              let hello = await answer(to: id, within: patience), hello.object["error"] == nil else { return false }
        guard write(["jsonrpc": "2.0", "method": "notifications/initialized"]) else { return false }
        guard showsCursor else { return true }
        // The driver's cursor shows where each click goes. Its usual glide takes 0.6 s or more; keep a short, visible move.
        let session = names.current
        for (tool, arguments) in [("set_agent_cursor_enabled", ["enabled": true, "session": session] as [String: Any]),
                                  ("set_agent_cursor_badge", ["show_session_label": false, "session": session]),
                                  ("set_agent_cursor_motion", ["session": session, "style": "signature_arc", "arc_size": 0, "timing": "fixed", "glide_duration_ms": 32, "dwell_after_click_ms": 0, "idle_hide_ms": 1500])] {
            if let id = send("tools/call", ["name": tool, "arguments": arguments]) { _ = await answer(to: id, within: 3) }
        }
        return true
    }

    func close() {
        process?.terminate()
        process = nil
        input = nil
        buffer = Data()
        let abandoned = waiting
        waiting = [:]
        abandoned.values.forEach { $0.resume(returning: nil) }
    }

    private func send(_ method: String, _ params: [String: Any]) -> Int? {
        nextID += 1
        return write(["jsonrpc": "2.0", "id": nextID, "method": method, "params": params]) ? nextID : nil
    }

    private func write(_ message: [String: Any]) -> Bool {
        guard let input, var data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        data.append(0x0A)
        return (try? input.write(contentsOf: data)) != nil
    }

    private func answer(to id: Int, within timeout: TimeInterval) async -> Reply? {
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { self.finish(id, nil) }
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: nil) } else { waiting[id] = continuation }
            }
        } onCancel: {
            Task { await self.finish(id, nil) }
        }
    }

    private func finish(_ id: Int, _ reply: Reply?) { waiting.removeValue(forKey: id)?.resume(returning: reply) }

    private func received(_ data: Data, from source: Process) {
        guard source === process else { return }
        guard !data.isEmpty else { return close() }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            buffer.removeSubrange(buffer.startIndex...end)
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue, object["method"] == nil else { continue }
            finish(id, Reply(object: object))
        }
    }
}
