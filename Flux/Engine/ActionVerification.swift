import AppKit
import Foundation

/// What an action should have done on the Mac. It is judged from a probe taken after the act, so "done" means it was seen to be done,
/// and not only that the driver accepted it.
enum ActionGoal: Equatable {
    /// The clipboard changed since `changeCountBefore`. With `picture`, what is on it must also include a picture type.
    case copied(changeCountBefore: Int, picture: Bool)
    /// The app with this process id is no longer running.
    case appGone(pid: Int)
    /// The window with this id is no longer open.
    case windowGone(id: Int)
    /// The app with this process id is the one in front.
    case frontmost(pid: Int)
    /// The page the browser shows is at this host (a subdomain or "www." of it counts). Only the host is compared.
    case pageShows(host: String)
}

/// What the Mac showed at one moment. A nil field means the probe could not look.
struct ActionProbe: Equatable {
    var changeCount: Int?
    /// Picture type identifiers on the clipboard. Nil when they cannot be read without macOS asking the user first.
    var pictureTypes: [String]?
    var appRunning: Bool?
    var windowOpen: Bool?
    /// The process id of the app in front, if it could be read.
    var frontPID: Int?
    /// The host of the page the browser shows, if it could be read. Never the whole address.
    var shownHost: String?
}

enum GoalVerdict: Equatable {
    case verified
    /// Not seen yet. Another look a moment later may settle it.
    case pending(String)
    /// Seen not to have happened.
    case refuted(String)
    /// Could not be looked at.
    case unknown(String)
}

enum ActionVerification {
    /// Identifiers of picture data on the clipboard. Only their names are compared; the data itself is never read.
    static let pictureIdentifiers: Set<String> = ["public.png", "public.tiff", "public.jpeg", "public.heic"]

    static func judge(_ goal: ActionGoal, _ probe: ActionProbe) -> GoalVerdict {
        switch goal {
        case .copied(let before, let picture):
            guard let now = probe.changeCount else { return .unknown("the clipboard could not be read") }
            guard now != before else { return .pending("the clipboard did not change") }
            guard picture else { return .verified }
            guard let types = probe.pictureTypes else {
                return .unknown("the clipboard changed, but its picture type could not be checked without a macOS prompt")
            }
            return types.contains(where: { pictureIdentifiers.contains($0) }) ? .verified : .refuted("the clipboard holds no picture")
        case .appGone:
            guard let running = probe.appRunning else { return .unknown("the app could not be looked up") }
            return running ? .pending("the app is still running") : .verified
        case .windowGone:
            guard let open = probe.windowOpen else { return .unknown("the window could not be looked up") }
            return open ? .pending("the window is still open") : .verified
        case .frontmost(let pid):
            guard let front = probe.frontPID else { return .unknown("the app in front could not be read") }
            return front == pid ? .verified : .pending("another app is in front")
        case .pageShows(let host):
            guard let shown = probe.shownHost else { return .unknown("the page could not be read") }
            return HostProof.shows(shown, asked: host) ? .verified : .pending("the page shows another address")
        }
    }

    /// Looks again after each wait until the goal is verified, then returns the last verdict. The probe is the only thing that touches the Mac.
    static func settle(_ goal: ActionGoal, waits: [Duration], probe: () async -> ActionProbe) async -> GoalVerdict {
        var verdict = judge(goal, await probe())
        var index = 0
        while verdict != .verified, index < waits.count {
            do { try await Task.sleep(for: waits[index]) } catch { break }
            verdict = judge(goal, await probe())
            index += 1
        }
        return verdict
    }
}

/// Reads what the clipboard counts and which picture types it holds. Never its contents, so nothing copied is read, kept or logged.
@MainActor
enum ClipboardCheck {
    static var changeCount: Int { NSPasteboard.general.changeCount }

    /// The picture types on the clipboard. Reading them programmatically can make macOS ask the user first, so this is looked at only
    /// when the user has already allowed Flux to read the clipboard. Nil otherwise, and the goal then says it could not be checked.
    static var pictureTypes: [String]? {
        let board = NSPasteboard.general
        guard board.accessBehavior == .alwaysAllow else { return nil }
        return (board.types ?? []).map(\.rawValue).filter { ActionVerification.pictureIdentifiers.contains($0) }
    }
}
