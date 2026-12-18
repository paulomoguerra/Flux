import Foundation
import Observation

/// Verify the selected subscription without displaying the account details returned by the CLI.
@Observable @MainActor
final class ClaudeConnection {
    enum State: Equatable { case off, checking, authenticated, ready, loginRequired, notInstalled, unavailable }
    private(set) var state: State = .off
    @ObservationIgnored private var probe: Task<Void, Never>?

    nonisolated static func authenticated(_ data: Data) -> Bool {
        guard let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return status["loggedIn"] as? Bool == true && status["authMethod"] as? String == "claude.ai"
    }

    func check(enabled: Bool) {
        probe?.cancel()
        guard enabled else { state = .off; return }
        guard let binary = Paths.resolve("claude") else { state = .notInstalled; return }
        state = .checking
        probe = Task {
            let result = try? await ProcessRunner.run(binary, ["auth", "status", "--json"], cwd: Paths.supportDirectory,
                timeout: 10, environment: OnDemandRunner.subscriptionEnvironment(Paths.childEnvironment))
            guard !Task.isCancelled else { return }
            guard let result, !result.stdout.isEmpty else { state = .unavailable; return }
            state = Self.authenticated(Data(result.stdout.utf8)) ? .authenticated : .loginRequired
        }
    }

    func requireLogin() async throws {
        if state == .off || state == .unavailable { check(enabled: true) }
        await probe?.value
        try Task.checkCancellation()
        switch state {
        case .ready, .authenticated: return
        case .loginRequired: throw TurnProblem(text: "Entre com sua assinatura pelo comando “claude auth login” e reconecte nos Ajustes.")
        case .notInstalled: throw ProcessError.notFound("Claude Code")
        default: throw TurnProblem(text: "Não consegui verificar a conexão do Claude Code. Reconecte nos Ajustes.")
        }
    }

    var isSignedIn: Bool { state == .authenticated || state == .ready }

    /// Waits for a check already under way. It never starts one, so it cannot change what Settings shows.
    func settled() async -> Bool {
        await probe?.value
        return isSignedIn
    }

    func completed(_ success: Bool) {
        if state != .off { state = success ? .ready : .unavailable }
    }

    /// The answer of a one-shot research process, run with `--output-format json`. Anything else is no answer.
    nonisolated static func researchAnswer(_ result: ProcessResult) throws -> String {
        guard result.status == 0, let data = result.stdout.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              event["is_error"] as? Bool != true, let text = event["result"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw JobError.noAnswer("Claude Code", status: result.status, detail: String(result.stderr.suffix(200)))
        }
        return text
    }

    nonisolated static func decision(_ result: ProcessResult, acted: Bool) throws -> TerraDecision {
        // The process can emit notices after its result. Never use stderr or an intermediate model
        // message as an instruction, and never print a raw JSON event into the pill.
        for line in result.stdout.split(whereSeparator: \.isNewline).reversed() {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  event["type"] as? String == "result" else { continue }
            guard result.status == 0, event["is_error"] as? Bool == false else { break }
            if let object = event["structured_output"] as? [String: Any] {
                let data = try JSONSerialization.data(withJSONObject: object)
                return try TerraDecision.decode(String(decoding: data, as: UTF8.self), alreadyActed: acted)
            }
            if let raw = event["result"] as? String, !raw.isEmpty {
                return try TerraDecision.decode(raw, alreadyActed: acted)
            }
        }
        throw TurnProblem(text: "O Claude Code não concluiu o pedido. Confira a conexão e o limite do plano nos Ajustes do Claude.")
    }
}
