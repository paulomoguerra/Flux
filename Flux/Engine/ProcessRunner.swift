import Foundation

/// Absolute paths for the command-line tools Flux drives. An app opened from Finder has no shell PATH.
enum Paths {
    private static let searchDirs: [String] = {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/bin", "/usr/bin", "/bin"]
    }()

    private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    static func resolve(_ name: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[name] { return hit }
        let found = searchDirs.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        if let found { cache[name] = found }
        return found
    }

    /// Flux collects nothing, and asks the tools it starts not to report its users either.
    private static let reportsNothing = ["DO_NOT_TRACK": "1", "DISABLE_TELEMETRY": "1", "DISABLE_ERROR_REPORTING": "1",
                                         "CUA_DRIVER_RS_TELEMETRY_ENABLED": "false"]
    /// Codex takes this as an option; it has no environment variable for it.
    static let codexReportsNothing = ["-c", "analytics.enabled=false"]
    /// The user's Codex skills are for programming. Flux cannot run them, and their list alone made every request some 3,700 tokens longer.
    static var codexWithoutSkills: [String] {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FLUX_WITH_SKILLS"] != nil { return [] }
        #endif
        return ["-c", "skills.include_instructions=false"]
    }

    static var childEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? ""
        env["PATH"] = (searchDirs + [existing]).filter { !$0.isEmpty }.joined(separator: ":")
        env.merge(reportsNothing) { _, off in off }
        return env
    }

    /// True inside an XCTest run, where the app is the test host. Its startup work and its files are never the real ones.
    static var isUnderTest: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    #if DEBUG
    /// Debug builds can run beside the real app with their own preferences and files:
    /// `--headless` for terminal test runs, `--profile Name` for a second window.
    /// A test host always gets a profile of its own, one per process. Its preferences (`AppSettings.store`), its support files
    /// (`supportDirectory`) and its vault (the default `AppSettings.vaultPath`) all follow that profile, so none of them is the real one.
    static let profile: String? = {
        let arguments = CommandLine.arguments
        if arguments.contains("--headless"), !arguments.contains("--profile") { return "Headless" }
        if let flag = arguments.firstIndex(of: "--profile"), flag + 1 < arguments.count { return arguments[flag + 1] }
        if isUnderTest { return "XCTest-\(ProcessInfo.processInfo.processIdentifier)" }
        return nil
    }()
    #endif

    static var supportDirectory: URL {
        var name = "Flux"
        #if DEBUG
        if let profile { name = "Flux-\(profile)" }
        #endif
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

struct ProcessResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

enum ProcessError: LocalizedError {
    case notFound(String)
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let name): "\(name) is not installed."
        case .timedOut(let name): "\(name) took too long and was stopped."
        }
    }
}

enum ProcessRunner {
    /// Runs a tool to completion off the main thread. Cancelling the calling task terminates the child.
    /// macOS takes accented letters apart in arguments ("ç" becomes "c" and a cedilla), so words the user will read go in `input`.
    static func run(
        _ executable: String,
        _ arguments: [String],
        cwd: URL? = nil,
        timeout: TimeInterval = 30,
        environment: [String: String]? = nil,
        input: String? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment ?? Paths.childEnvironment
        process.currentDirectoryURL = cwd
        let inPipe = input.map { _ in Pipe() }
        process.standardInput = inPipe ?? FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let collector = OutputCollector(onLine: onLine)
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            collector.appendOut(handle.availableData)
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            collector.appendErr(handle.availableData)
        }

        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let timer = DispatchWorkItem { [weak process] in
                    collector.timedOut = true
                    process?.terminate()
                }
                process.terminationHandler = { finished in
                    timer.cancel()
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    collector.appendOut(outPipe.fileHandleForReading.readDataToEndOfFile())
                    collector.appendErr(errPipe.fileHandleForReading.readDataToEndOfFile())
                    collector.flush()
                    if collector.timedOut {
                        continuation.resume(throwing: ProcessError.timedOut(URL(fileURLWithPath: executable).lastPathComponent))
                    } else {
                        continuation.resume(returning: ProcessResult(
                            status: finished.terminationStatus, stdout: collector.out, stderr: collector.err))
                    }
                }
                do {
                    try process.run()
                    if let input, let inPipe {
                        DispatchQueue.global().async {
                            // A child that ended without reading it all must not take Flux down with it.
                            _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                            try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                            try? inPipe.fileHandleForWriting.close()
                        }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var outData = Data()
    private var errData = Data()
    private var lineBuffer = Data()
    private let onLine: (@Sendable (String) -> Void)?
    var timedOut = false

    init(onLine: (@Sendable (String) -> Void)?) {
        self.onLine = onLine
    }

    var out: String { lock.withLock { String(decoding: outData, as: UTF8.self) } }
    var err: String { lock.withLock { String(decoding: errData, as: UTF8.self) } }

    func appendOut(_ data: Data) {
        guard !data.isEmpty else { return }
        var lines: [String] = []
        lock.withLock {
            outData.append(data)
            guard onLine != nil else { return }
            lineBuffer.append(data)
            while let newline = lineBuffer.firstIndex(of: 0x0A) {
                lines.append(String(decoding: lineBuffer[lineBuffer.startIndex..<newline], as: UTF8.self))
                lineBuffer.removeSubrange(lineBuffer.startIndex...newline)
            }
        }
        lines.forEach { onLine?($0) }
    }

    func appendErr(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { errData.append(data) }
    }

    func flush() {
        let rest: String? = lock.withLock {
            guard onLine != nil, !lineBuffer.isEmpty else { return nil }
            defer { lineBuffer.removeAll() }
            return String(decoding: lineBuffer, as: UTF8.self)
        }
        if let rest { onLine?(rest) }
    }
}
