import Foundation

/// Usage data for whoever chose to share it. Off until the person turns it on in Settings › Privacy.
/// It carries the codes of the technical log and nothing else: which features and which AI were used and how it went. No words, names of
/// people or of the apps Flux acted on, dates, or a number that follows a person from one day to the next. The receiver is in `server/`.
enum Telemetry {
    static let endpoint = URL(string: "https://flux-telemetry.vercel.app/api/events")!

    struct Event: Codable, Equatable {
        let turn: Int
        let event: String
        let status: String
        let operation: String
        let code: String
        let ms: Int?
    }

    struct Batch: Codable {
        var schema = 1
        /// Lets the receiver notice the same batch arriving twice.
        var batch = UUID()
        /// Made at each launch, different from the one in the local log, and never written down.
        let session: String
        let version: String
        let revision: String
        let system: Int
        let events: [Event]
    }

    static var isOn: Bool { AppSettings.store.bool(forKey: "shareTelemetry") }

    /// What leaves the Mac for one line of the log, or nil. The names of apps become what they are for.
    static func event(from entry: Diagnostics.Entry) -> Event? {
        guard entry.event != .workspace else { return nil }
        func plain(_ word: String) -> String { ["whatsapp": "chat", "brave": "browser"][word] ?? word }
        return Event(turn: entry.turn, event: entry.event.rawValue, status: entry.status.rawValue,
                     operation: plain(entry.operation), code: entry.event == .launch ? "none" : plain(entry.code),
                     ms: entry.ms.map { min($0, 86_400_000) })
    }

    static func batch(_ events: [Event], session: String) -> Batch {
        let info = Bundle.main.infoDictionary ?? [:]
        return Batch(session: session, version: info["CFBundleShortVersionString"] as? String ?? "0",
                     revision: info["FluxRevision"] as? String ?? "dev",
                     system: ProcessInfo.processInfo.operatingSystemVersion.majorVersion, events: events)
    }

    private static let connection: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        // The usual headers would tell the person's languages and the exact system.
        config.httpAdditionalHeaders = ["User-Agent": "Flux", "Accept-Language": "*"]
        return URLSession(configuration: config)
    }()

    static func post(_ body: Data, done: @escaping @Sendable (Bool) -> Void) {
        var target = endpoint
        #if DEBUG
        if let other = ProcessInfo.processInfo.environment["FLUX_TELEMETRY_URL"].flatMap(URL.init(string:)) { target = other }
        #endif
        var request = URLRequest(url: target)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        connection.dataTask(with: request) { _, response, _ in
            // A batch refused for its content would be refused again. No answer, a busy server or a full day is worth another try.
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            done((200..<300).contains(status) || [400, 413].contains(status))
        }.resume()
    }

    static func cancel() { connection.getAllTasks { $0.forEach { $0.cancel() } } }
}

/// Holds events until there are enough to send together. Every member is used on `queue` only.
final class TelemetryOutbox: @unchecked Sendable {
    typealias Post = (_ body: Data, _ done: @escaping @Sendable (Bool) -> Void) -> Void
    /// The receiver takes no more than this at once.
    static let limit = 200

    private let queue: DispatchQueue
    private let session: String
    private let size: Int
    private let delay: TimeInterval
    private let isOn: () -> Bool
    private let post: Post
    private var waiting: [Telemetry.Event] = []
    /// A batch that got no answer. It goes again as it was, so the receiver can tell it is the same one.
    private var unanswered: Telemetry.Batch?
    private var scheduled = false
    private var sending = false
    /// After a batch did not arrive, the next try waits for the timer instead of every new event.
    private var resting = false
    /// Changes when the person turns sharing off, so a batch that failed before cannot come back after.
    private var round = 0
    private var whenEmpty: (@Sendable () -> Void)?

    init(queue: DispatchQueue, session: String, size: Int = 50, delay: TimeInterval = 600,
         isOn: @escaping () -> Bool = { Telemetry.isOn }, post: @escaping Post = Telemetry.post) {
        (self.queue, self.session, self.size, self.delay, self.isOn, self.post) = (queue, session, size, delay, isOn, post)
    }

    func add(_ entry: Diagnostics.Entry) {
        guard isOn(), let event = Telemetry.event(from: entry) else { return }
        waiting.append(event)
        if waiting.count > 1_000 { waiting.removeFirst(waiting.count - 1_000) }
        if waiting.count >= size, !sending, !resting { send() } else { schedule() }
    }

    func discard() {
        round += 1
        waiting = []
        unanswered = nil
    }

    /// Sends everything that is left, one batch after another, and then calls `finished`. Stops at the first that does not arrive.
    func drain(then finished: @escaping @Sendable () -> Void) {
        whenEmpty = finished
        if !sending { send() }
    }

    func send() {
        guard !sending else { return }
        guard isOn(), let batch = unanswered ?? next(), let body = try? JSONEncoder().encode(batch) else { return rest() }
        let began = round
        unanswered = nil
        sending = true
        post(body) { [self] delivered in
            queue.async { [self] in
                sending = false
                resting = !delivered
                if !delivered, began == round, isOn() { unanswered = batch }
                if whenEmpty != nil, delivered { send() } else { rest() }
            }
        }
    }

    private func next() -> Telemetry.Batch? {
        guard !waiting.isEmpty else { return nil }
        let events = Array(waiting.prefix(Self.limit))
        waiting.removeFirst(events.count)
        return Telemetry.batch(events, session: session)
    }

    private func rest() {
        if unanswered != nil || !waiting.isEmpty { schedule() }
        whenEmpty?()
        whenEmpty = nil
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.scheduled = false
            self?.resting = false
            self?.send()
        }
    }
}
