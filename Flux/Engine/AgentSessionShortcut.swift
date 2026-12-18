import Foundation

/// The strict shortcuts structured mode answers on this Mac, without the provider: the time, the date and plain arithmetic
/// (`QuickAnswer`), one installed app to open, and a clear scroll (`QuickCommand`). The whole sentence must be one of these.
/// Anything else, a command that changes something, or an app that is not installed goes to the brain as before.
enum AgentShortcut {
    /// `apps` maps a name to an installed app's bundle identifier, or nil. Only installed apps can be opened by a shortcut.
    static func isStrict(_ text: String, language: Lang, now: Date = Date(), apps: (String) -> String?) -> Bool {
        if QuickAnswer.reply(to: text, now: now, language: language) != nil { return true }
        let reading = QuickCommand.read(text, apps: apps)
        return !reading.commands.isEmpty && reading.rest.isEmpty && reading.commands.allSatisfy { $0.isHarmless }
    }
}
