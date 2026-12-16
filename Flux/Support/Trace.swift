import Foundation

/// Debug builds only: prints how long each stage of a turn took, when FLUX_TRACE is set.
enum Trace {
    #if DEBUG
    nonisolated(unsafe) private static var origin: Date?
    private static let enabled = ProcessInfo.processInfo.environment["FLUX_TRACE"] != nil
    #endif

    static func start(_ label: String, since: Date = Date()) {
        #if DEBUG
        guard enabled else { return }
        origin = since
        print(String(format: "TRACE %6.3f  %@", Date().timeIntervalSince(since), label))
        fflush(stdout)
        #endif
    }

    /// A line with the wall-clock time, outside any turn.
    static func note(_ label: String) {
        #if DEBUG
        guard enabled else { return }
        print("TRACE \(Date().formatted(.dateTime.hour().minute().second()))  \(label)")
        fflush(stdout)
        #endif
    }

    static func mark(_ label: String) {
        #if DEBUG
        guard enabled, let origin else { return }
        print(String(format: "TRACE %6.3f  %@", Date().timeIntervalSince(origin), label))
        fflush(stdout)
        #endif
    }
}
