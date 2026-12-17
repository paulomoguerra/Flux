import Foundation

/// Portuguese with English in it. The recognizer in macOS writes live but hears one language: "pull request" comes out as "pulo recueste".
/// So Whisper hears the finished sentence once more, and a brain is given both. On 96 invented sentences with English words, 24% of the
/// words were wrong with macOS alone, 13% with Whisper alone, and 3% once Codex read the two together.
enum SecondEar {
    static let repo = SpeechRecognizer.whisperTurbo.rawValue

    struct Reading: Equatable {
        var text: String
        /// What the other recognizer wrote, when it differs.
        var other: String?
    }

    /// "Para", "sim", "rola pra baixo" and "abre o Safari" are done at once: nothing in them is worth a third of a second.
    static func isNeeded(after first: String) -> Bool {
        guard !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !HandsFree.isStop(first), !HandsFree.isGoodbye(first),
              // Only a short one is an answer: the "no" of "no título" is not the English one.
              SafetyGate.parseAnswer(first) == .unclear || first.split(whereSeparator: \.isWhitespace).count > 3, QuickAnswer.reply(to: first, language: .pt) == nil else { return false }
        let reading = QuickCommand.read(first) { AppIndex.shared.bundleID(for: $0) }
        guard !reading.commands.isEmpty, reading.rest.isEmpty else { return true }
        // An installed app was recognised by its name. The name of a button, a site or a search can be anything.
        return reading.commands.contains {
            switch $0 {
            case .openApp, .quitApp, .scroll, .keys, .volume, .again, .littleMore: false
            case .press, .searchWeb, .openSite: true
            }
        }
    }

    /// Whisper's is the better text of the two. When it has far more or far fewer words, it made them up or lost them.
    static func choose(_ first: String, _ second: String?) -> Reading {
        guard let second = second?.trimmingCharacters(in: .whitespacesAndNewlines), !second.isEmpty, !SpeechEngine.looksForeign(second) else { return Reading(text: first) }
        func words(_ text: String) -> [Substring] { AppIndex.fold(text).split { !$0.isLetter && !$0.isNumber } }
        let a = words(first), b = words(second)
        guard a != b else { return Reading(text: first) }
        guard !b.isEmpty, b.count <= a.count * 2 + 1, a.count <= b.count * 2 + 1 else { return Reading(text: first, other: b.isEmpty ? nil : second) }
        return Reading(text: second, other: first)
    }
}
