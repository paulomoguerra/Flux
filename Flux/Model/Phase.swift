import Foundation

/// What Flux is doing right now. One value drives the core animation, the HUD and the menu bar icon.
enum Phase: Equatable {
    case idle
    case listening
    case transcribing
    case thinking
    case acting(String)
    case delegating(String)
    case speaking
    case confirming(String)

    var label: String {
        switch self {
        case .idle: "STANDBY"
        case .listening: "LISTENING"
        case .transcribing: "DECODING"
        case .thinking: "THINKING"
        case .acting: "ACTING"
        case .delegating: "ON-DEMAND BRAIN"
        case .speaking: "SPEAKING"
        case .confirming: "CONFIRM?"
        }
    }

    var isBusy: Bool { self != .idle }
}

enum Lang: String {
    case pt, en
}

struct TranscriptEntry: Identifiable, Equatable {
    enum Kind: Equatable { case user, flux, action, system, alert }
    let id = UUID()
    let kind: Kind
    var text: String
    let time = Date()
    /// Something the user asked to be told about: it stays on the pill until it is closed or they speak again.
    var stays = false
}

struct BrainStatus: Equatable {
    var ollamaUp = false
    var fastModelInstalled = false
    var fastModelLoaded = false
    var loadedBytes: Int64 = 0
    var speechLoaded = false
}
