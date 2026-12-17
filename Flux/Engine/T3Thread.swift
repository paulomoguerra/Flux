import Foundation

/// The conversation open in T3 Code, reached through T3 Code's own command instead of its button. The button changes name, symbol and
/// effect with what the agent is doing; `t3 thread send` always means the same: start when the agent is idle, wait in line when it works.
enum T3Thread {
    /// `t3code://app/#/<environment>/<thread>`. A thread not started yet, or one that lives on another machine, has none.
    static func id(in address: String?, environment: String? = environment) -> String? {
        guard let address, let environment, !environment.isEmpty, let hash = address.firstIndex(of: "#"), address.hasPrefix("t3code://") else { return nil }
        let path = address[address.index(after: hash)...].split(separator: "?").first.map(String.init) ?? ""
        let parts = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard parts.count >= 2, parts[0] == environment, parts[1].count > 8, parts[1].wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9:_.-]*/) != nil else { return nil }
        return parts[1]
    }

    /// This Mac, as T3 Code names it.
    static var environment: String? {
        #if DEBUG
        if let given = ProcessInfo.processInfo.environment["FLUX_T3_ENVIRONMENT"] { return given }
        #endif
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata/environment-id")
        return (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum Delivery: Equatable {
        case started, queued, answered
        func reply(pt: Bool) -> String {
            switch self {
            case .started: pt ? "Enviei no T3 Code." : "Sent in T3 Code."
            case .queued: pt ? "Coloquei a mensagem na fila do T3 Code." : "Queued the message in T3 Code."
            case .answered: pt ? "O agente esperava uma resposta, e mandei essa." : "The agent was waiting for an answer, and I sent this one."
            }
        }
    }

    enum Problem: Error, Equatable {
        /// Nothing was sent, so the button may still be tried.
        case unavailable
        /// Nobody knows. It must not go out a second time.
        case unconfirmed
    }

    static func receipt(_ output: String) -> Delivery? {
        guard let start = output.firstIndex(of: "{"), let object = try? JSONSerialization.jsonObject(with: Data(output[start...].utf8)) as? [String: Any] else { return nil }
        return switch object["delivery"] as? String {
        case "queued": .queued
        case "started", "steered", "restarted": .started
        case "answered": .answered
        default: nil
        }
    }

    /// What the command says before anything leaves it. Any other error may have come after T3 Code already had the message.
    static func isRefusal(_ said: String) -> Bool {
        said.contains(/(?i)no running T3 Code server|no T3 Code project matches|provider instance .* is (?:disabled|not)|is not advertised|thread .*(?:not found|does not exist|was not found|is no longer available)|no thread|unknown (?:thread|project|provider|model)/)
    }

    static func send(_ text: String, to thread: String) async throws -> Delivery {
        var command = Paths.resolve("t3")
        #if DEBUG
        // A test never reaches the conversations of whoever runs it.
        if Toolbox.onlyApp != nil { command = ProcessInfo.processInfo.environment["FLUX_T3_COMMAND"] }
        #endif
        guard let command else { throw Problem.unavailable }
        try Task.checkCancellation()
        let result: ProcessResult
        do { result = try await ProcessRunner.run(command, ["thread", "send", "--json", thread, "-"], timeout: 25, input: text) }
        catch is ProcessError { throw Problem.unconfirmed }
        if let delivery = receipt(result.stdout) { return delivery }
        throw result.status != 0 && !Task.isCancelled && isRefusal(result.stderr + result.stdout) ? Problem.unavailable : Problem.unconfirmed
    }
}
