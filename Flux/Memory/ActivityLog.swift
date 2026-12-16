import Foundation

/// How long each app was in front while the person was actually using the Mac, per day.
/// Only app names and seconds are kept: no window titles, no screen contents.
struct ActivityLog {
    private(set) var days: [String: [String: Double]] = [:]
    let file: URL
    static let keptDays = 14

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            days = decoded
        }
    }

    static func key(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    mutating func credit(app: String, seconds: Double, on date: Date = Date()) {
        guard !app.isEmpty, seconds > 0 else { return }
        days[Self.key(for: date), default: [:]][app, default: 0] += seconds
        let keep = Set(days.keys.sorted().suffix(Self.keptDays))
        days = days.filter { keep.contains($0.key) }
    }

    func top(on date: Date = Date(), count: Int = 4) -> [(app: String, seconds: Double)] {
        (days[Self.key(for: date)] ?? [:]).sorted { $0.value > $1.value }.prefix(count).map { ($0.key, $0.value) }
    }

    func week(count: Int = 6) -> [(app: String, seconds: Double)] {
        var totals: [String: Double] = [:]
        for day in days.keys.sorted().suffix(7) {
            for (app, seconds) in days[day] ?? [:] { totals[app, default: 0] += seconds }
        }
        return totals.sorted { $0.value > $1.value }.prefix(count).map { ($0.key, $0.value) }
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// One line for the brain, or nil when there is nothing worth saying yet.
    func summary(on date: Date = Date()) -> String? {
        let today = top(on: date).filter { $0.seconds >= 60 }
        guard !today.isEmpty else { return nil }
        return "Apps used most today: " + today.map { "\($0.app) (\(Self.duration($0.seconds)))" }.joined(separator: ", ") + "."
    }

    var markdown: String {
        var lines = ["# Activity", "", "Which apps were in front while you were using the Mac. Flux rewrites this file; only app names and time are kept.", ""]
        lines += ["## Today", ""]
        let today = top(count: 12)
        lines += today.isEmpty ? ["Nothing yet."] : today.map { "- \($0.app): \(Self.duration($0.seconds))" }
        lines += ["", "## Last 7 days", ""]
        let recent = week(count: 12)
        lines += recent.isEmpty ? ["Nothing yet."] : recent.map { "- \($0.app): \(Self.duration($0.seconds))" }
        return lines.joined(separator: "\n") + "\n"
    }

    func save(markdownTo vaultFile: URL?) {
        if let data = try? JSONEncoder().encode(days) { try? data.write(to: file, options: .atomic) }
        if let vaultFile { try? markdown.write(to: vaultFile, atomically: true, encoding: .utf8) }
    }
}
