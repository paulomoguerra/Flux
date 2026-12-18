import Foundation

enum AgentResearchError: Error, Equatable {
    case timedOut
}

/// Background research for the task record. Flux keeps working while it runs, so it has hard limits: at most
/// `maxRunning` questions at once, a time limit for each, and a size cap on what comes back. A result that arrives after
/// a stop or a new conversation is dropped, so an old question never lands in a new conversation.
///
/// The question is run by a read-only, separate provider session (`OnDemandRunner.research`); this class owns only the
/// lifecycle: launching, watching, timing out and stopping.
@MainActor
final class AgentResearch {
    static let maxRunning = 2
    static let maxQuestion = 400
    static let maxAnswer = 6_000

    struct Job: Equatable, Identifiable {
        let id: UUID
        let question: String
        let started: Date
    }

    enum Start: Equatable {
        case started(UUID)
        /// `maxRunning` questions are already out; nothing new starts.
        case busy
        case empty
    }

    private struct Running {
        let job: Job
        let epoch: Int
        let finish: (Job, Result<String, Error>) -> Void
        let work: Task<Result<String, Error>, Never>
        let limit: Task<Void, Never>
        let driver: Task<Void, Never>
    }

    private(set) var jobs: [Job] = []
    private var running: [UUID: Running] = [:]
    /// Bumped by every stop. Work that started under an older number is ignored when it ends.
    private var epoch = 0
    private let timeout: Duration

    init(timeout: Duration = .seconds(180)) {
        self.timeout = timeout
    }

    /// Starts one question and returns at once. `finish` runs on the main actor exactly once, unless the question is stopped first.
    func start(question: String, lang: Lang, now: Date,
               run: @escaping (String, Lang) async throws -> String,
               finish: @escaping (Job, Result<String, Error>) -> Void) -> Start {
        let question = AgentText.clip(question.trimmingCharacters(in: .whitespacesAndNewlines), limit: Self.maxQuestion)
        guard !question.isEmpty else { return .empty }
        guard jobs.count < Self.maxRunning else { return .busy }
        let job = Job(id: UUID(), question: question, started: now)
        let current = epoch
        let work = Task { () -> Result<String, Error> in
            do {
                return .success(try await run(question, lang))
            } catch {
                return .failure(error)
            }
        }
        let limit = Task { @MainActor [weak self, timeout] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.conclude(job.id, epoch: current, .failure(AgentResearchError.timedOut))
        }
        let driver = Task { @MainActor [weak self] in
            let outcome = await work.value
            self?.conclude(job.id, epoch: current, outcome)
        }
        running[job.id] = Running(job: job, epoch: current, finish: finish, work: work, limit: limit, driver: driver)
        jobs.append(job)
        return .started(job.id)
    }

    /// Stops every question in progress and drops their results. Returns how many were running.
    @discardableResult
    func stopAll() -> Int {
        let count = running.count
        for entry in running.values {
            entry.work.cancel()
            entry.limit.cancel()
            entry.driver.cancel()
        }
        running = [:]
        jobs = []
        epoch += 1
        return count
    }

    /// The first result, or the time limit, whichever comes first. A late one from a stopped run is dropped.
    private func conclude(_ id: UUID, epoch current: Int, _ outcome: Result<String, Error>) {
        guard current == epoch, let entry = running.removeValue(forKey: id) else { return }
        jobs.removeAll { $0.id == id }
        entry.work.cancel()
        entry.limit.cancel()
        entry.driver.cancel()
        switch outcome {
        case .success(let text):
            entry.finish(entry.job, .success(AgentText.clip(text, limit: Self.maxAnswer)))
        case .failure(let error):
            entry.finish(entry.job, .failure(error))
        }
    }
}
