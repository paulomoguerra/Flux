import Foundation
import Observation

enum OnDemandBrain: String, CaseIterable, Identifiable {
    case claudeCode, codex, local
    var id: String { rawValue }
    var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .local: "Local model"
        }
    }
    var shortName: String {
        switch self {
        case .claudeCode: "CLAUDE"
        case .codex: "CODEX"
        case .local: "LOCAL"
        }
    }
}

enum ClaudeModel: String, CaseIterable {
    case haiku = "claude-haiku-5-5"
    case sonnet = "claude-sonnet-5-5"
    case opus = "claude-opus-5-5"
    case fable = "claude-fable-5-2"

    var title: String {
        switch self {
        case .haiku: "Haiku 5.5"
        case .sonnet: "Sonnet 5.5"
        case .opus: "Opus 5.5"
        case .fable: "Fable 5.2"
        }
    }
}

enum CodexModel: String, CaseIterable {
    case terra = "gpt-6.1-terra"
    case luna = "gpt-6-luna"
    case astra63 = "gpt-6.3-astra"
    case sol62 = "gpt-6.2-sol"
    case astra62 = "gpt-6.2-astra"
    case sol61 = "gpt-6.1-sol"
    case astra60 = "gpt-6-astra"
    case sol60 = "gpt-6-sol"
    case luna56 = "gpt-5.6-luna"

    var title: String {
        let parts = rawValue.split(separator: "-")
        return "GPT-\(parts[1]) \(parts[2].capitalized)"
    }
    var name: String { self == .terra ? "Terra" : self == .luna ? "Luna" : title }
}

enum ModelEffort: String, CaseIterable {
    case low, medium, high, xhigh, max
    var title: String { self == .xhigh ? "XHigh" : rawValue.capitalized }
}

/// Which brain takes each request first.
enum FirstBrain: String, CaseIterable, Identifiable {
    /// The fast local model answers and acts, and hands longer jobs to the on-demand brain.
    case fast
    /// The selected provider gets requests that deterministic local commands cannot complete.
    case onDemand
    var id: String { rawValue }
}

/// The two interfaces Flux ships with. Everything underneath is the same.
enum Look: String, CaseIterable, Identifiable {
    case studio, neon
    var id: String { rawValue }
    var title: String {
        switch self {
        case .neon: "Neon"
        case .studio: "Studio"
        }
    }
}

enum SpeechRecognizer: String, CaseIterable, Identifiable {
    /// The fewest wrong words in Portuguese with English in it, measured on 18/12/2026. 2.4 GB.
    case cohere = "nativ-community/cohere-transcribe-2.0-8bit"
    /// Close to Whisper in a fifth of the size, and twice as fast.
    case cohereNano = "nativ-community/cohere-transcribe-2.0-nano-8bit"
    /// Built into macOS. Writes while you speak; the others wait for the end.
    case apple = "apple"
    case parakeet = "mlx-community/parakeet-tdt-0.6b-v3"
    case whisperTurbo = "mlx-community/whisper-large-v3-turbo"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cohere: "Cohere Transcribe 2.0"
        case .cohereNano: "Cohere Transcribe 2.0 Nano"
        case .apple: "macOS (live)"
        case .parakeet: "Parakeet v3"
        case .whisperTurbo: "Whisper Large v3 Turbo"
        }
    }

    /// How each recognizer names a language. The last two are only compared in `--eval` runs.
    static func code(for language: String, repo: String) -> String {
        if repo.contains("nemotron") { return language == "pt" ? "pt-BR" : language }
        if repo.contains("Qwen3-ASR") { return language == "pt" ? "Portuguese" : "English" }
        return language
    }
}

/// The language the user speaks to Flux. A fixed language helps recognizers with accents and short commands.
enum SpokenLanguage: String, CaseIterable, Identifiable {
    case portuguese = "pt", english = "en", both
    var id: String { rawValue }
    var title: String {
        switch self {
        case .portuguese: "Portuguese"
        case .english: "English"
        case .both: "Portuguese and English"
        }
    }
    /// The code recognizers are told, or nil to let them detect it.
    var code: String? { self == .both ? nil : rawValue }
    /// The language Flux shows itself in. Someone who mixes the two is shown the one their Mac is in.
    var isPortuguese: Bool { self == .portuguese || self == .both && Locale.preferredLanguages.first?.hasPrefix("pt") == true }
}

struct HotkeyChoice: Identifiable, Hashable {
    let id: String
    let title: String
    let keyCode: UInt32
    let modifiers: UInt32

    /// During a session only: switches the pill between talking and typing.
    static let type = HotkeyChoice(id: "ctrl-opt-t", title: "⌃⌥ T", keyCode: 17, modifiers: 0x1800)
    static let stop = HotkeyChoice(id: "ctrl-opt-esc", title: "⌃⌥ Esc", keyCode: 53, modifiers: 0x1800)
}

struct VoiceChoice: Identifiable, Hashable {
    let id: String
    let title: String
    static let portuguese: [VoiceChoice] = [
        .init(id: "pm_alex", title: "Alex"),
        .init(id: "pf_dora", title: "Dora"),
        .init(id: "pm_santa", title: "Santa"),
    ]
    static let english: [VoiceChoice] = [
        .init(id: "am_michael", title: "Michael"),
        .init(id: "af_heart", title: "Heart"),
        .init(id: "bm_george", title: "George (British)"),
        .init(id: "bf_emma", title: "Emma (British)"),
        .init(id: "am_puck", title: "Puck"),
        .init(id: "af_bella", title: "Bella"),
    ]
}

@MainActor
@Observable
final class AppSettings {
    /// Test runs keep their own preferences, so they never change the real ones.
    #if DEBUG
    nonisolated(unsafe) static let store = Paths.profile
        .flatMap { UserDefaults(suiteName: "io.github.paulomoguerra.flux.\($0.lowercased())") } ?? .standard
    #else
    nonisolated(unsafe) static let store = UserDefaults.standard
    #endif
    static let shared = AppSettings(defaults: store)

    var fastModel: String { didSet { save("fastModel", fastModel) } }
    var keepWarm: Bool { didSet { save("keepWarm", keepWarm) } }
    var coldMinutes: Int { didSet { save("coldMinutes", coldMinutes) } }

    var firstBrain: FirstBrain { didSet { save("firstBrain", firstBrain.rawValue) } }
    var onDemand: OnDemandBrain { didSet { save("onDemand", onDemand.rawValue) } }
    var claudeModel: ClaudeModel { didSet { save("claudeModel", claudeModel.rawValue) } }
    var codexModel: CodexModel { didSet { save("codexModel", codexModel.rawValue) } }
    var modelEffort: ModelEffort { didSet { save("modelEffort", modelEffort.rawValue) } }
    var fastDecisions: Bool { didSet { save("fastDecisions", fastDecisions) } }
    var shareContext: Bool { didSet { save("shareContext", shareContext) } }
    var localHeavyModel: String { didSet { save("localHeavyModel", localHeavyModel) } }
    var askBeforeDelegating: Bool { didSet { save("askBeforeDelegating", askBeforeDelegating) } }
    var allowDelegateShell: Bool { didSet { save("allowDelegateShell", allowDelegateShell) } }
    var workspacePath: String { didSet { save("workspacePath", workspacePath) } }

    var dictionary: VoiceDictionary {
        didSet { if let data = try? JSONEncoder().encode(dictionary) { save("voiceDictionary", data) } }
    }
    var recognitionHints: [String] { dictionary.hints(adding: AppIndex.shared.hints) }
    var persistentPill: Bool { didSet { save("persistentPill", persistentPill) } }
    var instantNavigation: Bool { didSet { save("instantNavigation", instantNavigation) } }
    var expandedPill: Bool { didSet { save("expandedPill", expandedPill) } }
    var taskMemory: Bool { didSet { save("taskMemory", taskMemory) } }
    var pillPosition: PillPosition? {
        didSet {
            if let pillPosition, let data = try? JSONEncoder().encode(pillPosition) { save("pillPosition", data) }
            else { defaults.removeObject(forKey: "pillPosition") }
        }
    }
    var onlyMyVoice: Bool { didSet { save("onlyMyVoice", onlyMyVoice) } }
    var strictVoice: Bool { didSet { save("strictVoice", strictVoice) } }
    var recognizer: SpeechRecognizer { didSet { save("recognizer", recognizer.rawValue) } }
    var spokenLanguage: SpokenLanguage { didSet { save("spokenLanguage", spokenLanguage.rawValue) } }
    var voicePT: String { didSet { save("voicePT", voicePT) } }
    var voiceEN: String { didSet { save("voiceEN", voiceEN) } }
    var speakReplies: Bool { didSet { save("speakReplies", speakReplies) } }

    var rememberThings: Bool { didSet { save("rememberThings", rememberThings) } }
    var learnSkills: Bool { didSet { save("learnSkills", learnSkills) } }
    var trackActivity: Bool { didSet { save("trackActivity", trackActivity) } }
    /// Follows the window in use while Flux runs. Off by default. Nothing it notices is written to the journal or to memory.
    var liveAwareness: Bool {
        didSet {
            save("liveAwareness", liveAwareness)
            NotificationCenter.default.post(name: LiveAwareness.changed, object: nil)
        }
    }
    var keepJournal: Bool { didSet { save("keepJournal", keepJournal) } }
    var keepDiagnostics: Bool {
        didSet {
            save("keepDiagnostics", keepDiagnostics)
            if !keepDiagnostics { Diagnostics.erase() }
        }
    }
    /// Contacts, messages, photos and the rest, through iMCP.
    var appleData: Bool {
        didSet {
            save("appleData", appleData)
            AppleData.shared.reconnect()
        }
    }
    var shareTelemetry: Bool {
        didSet {
            save("shareTelemetry", shareTelemetry)
            if !shareTelemetry { Diagnostics.discardUnsent() }
        }
    }
    var vaultPath: String { didSet { save("vaultPath", vaultPath) } }

    var look: Look { didSet { save("look", look.rawValue) } }
    /// True while Settings waits for a new talk shortcut, so pressing the current one does not start talking.
    var recordingShortcut = false
    var talkShortcut: TalkShortcut {
        didSet { if let data = try? JSONEncoder().encode(talkShortcut) { save("talkShortcut", data) } }
    }
    var showHUD: Bool { didSet { save("showHUD", showHUD) } }
    var userName: String { didSet { save("userName", userName) } }

    /// The on-demand brain as people know it: the product, or the local model's own name.
    var onDemandName: String { modelName(for: onDemand) }

    func modelName(for brain: OnDemandBrain) -> String {
        switch brain {
        case .codex: codexModel.name
        case .claudeCode: claudeModel.title
        case .local: localHeavyModel
        }
    }

    var primaryProvider: OnDemandBrain { firstBrain == .fast ? .local : onDemand }

    func select(_ provider: OnDemandBrain) {
        if provider == .local { firstBrain = .fast; return }
        onDemand = provider
        firstBrain = .onDemand
    }

    var structuredDecisions: Bool { cloudFirst }
    var terraDecides: Bool { primaryProvider == .codex && codexModel == .terra }
    var primaryName: String { firstBrain == .fast ? fastModelName : onDemandName }
    var cloudFirst: Bool { firstBrain == .onDemand && onDemand != .local }
    var codexArguments: [String] {
        ["--model", codexModel.rawValue, "-c", "model_reasoning_effort=\"\(modelEffort.rawValue)\""]
    }
    var claudeArguments: [String] { ["--model", claudeModel.rawValue, "--effort", modelEffort.rawValue] }

    /// The fast model's family, as people say it: "gemma4:e4b-it-qat" is Gemma.
    var fastModelName: String {
        if usesSystemBrain { return SystemBrain.name }
        let family = fastModel.prefix { $0.isLetter }
        return family.isEmpty ? fastModel : family.prefix(1).uppercased() + family.dropFirst()
    }

    /// The model that comes with macOS answers first; Ollama is not needed.
    /// The model that looks at pictures was once offered as a brain. It cannot follow orders, so macOS answers in its place.
    var usesSystemBrain: Bool { fastModel == SystemBrain.modelID || fastModel == Eyes.model }
    /// Something of ours sits in memory: Ollama's model, a downloaded recognizer or the voices. macOS looks after its own.
    var hasModelsToLoad: Bool { (!structuredDecisions && !usesSystemBrain) || !hearsLive || hearsTwice || speakReplies }
    /// macOS listens and another brain answers. Nil when macOS does both.
    func modelsInUse(pt: Bool) -> String? {
        guard cloudFirst else { return nil }
        return pt ? "Ouve com o macOS e responde com o \(primaryName). Nada para carregar."
                  : "Listens with macOS and answers with \(primaryName). Nothing to load."
    }
    /// macOS writes while the user speaks, and Whisper hears the whole sentence again for the words in the other language.
    var hearsTwice: Bool { recognizer == .apple && spokenLanguage == .both }
    /// The recognizer that has to be in memory.
    var loadedRecognizer: String { hearsTwice ? SecondEar.repo : recognizer.rawValue }
    /// The recognizer built into macOS listens, word by word.
    var hearsLive: Bool { recognizer == .apple && !onlyMyVoice }

    var vaultURL: URL {
        URL(fileURLWithPath: (vaultPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    var workspaceURL: URL {
        URL(fileURLWithPath: (workspacePath as NSString).expandingTildeInPath, isDirectory: true)
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 15/12/2026: Flux moved to the model and the recognizer in macOS, and to written replies. Once, for whoever
        // used it before; after that every choice in Settings stands.
        if defaults.object(forKey: "movedToSystemModels") == nil {
            for key in ["fastModel", "recognizer", "speakReplies", "firstBrain"] { defaults.removeObject(forKey: key) }
            defaults.set(true, forKey: "movedToSystemModels")
        }
        // 17/12/2026: replies left the pill and float near the pointer. Once, so a pill that was open to show them goes back
        // to its strip; opening it again keeps the text there.
        if defaults.object(forKey: "movedToFloatingText") == nil {
            defaults.removeObject(forKey: "expandedPill")
            defaults.set(true, forKey: "movedToFloatingText")
        }
        let saved = defaults.string(forKey: "fastModel")
        fastModel = saved == Eyes.model ? SystemBrain.modelID : saved ?? SystemBrain.modelID
        keepWarm = defaults.bool(forKey: "keepWarm")
        coldMinutes = defaults.object(forKey: "coldMinutes") as? Int ?? 5
        firstBrain = FirstBrain(rawValue: defaults.string(forKey: "firstBrain") ?? "") ?? .fast
        onDemand = OnDemandBrain(rawValue: defaults.string(forKey: "onDemand") ?? "") ?? .claudeCode
        claudeModel = ClaudeModel(rawValue: defaults.string(forKey: "claudeModel") ?? "") ?? .haiku
        codexModel = CodexModel(rawValue: defaults.string(forKey: "codexModel") ?? "") ?? .terra
        modelEffort = ModelEffort(rawValue: defaults.string(forKey: "modelEffort") ?? "") ?? .low
        fastDecisions = defaults.bool(forKey: "fastDecisions")
        shareContext = defaults.bool(forKey: "shareContext")
        localHeavyModel = defaults.string(forKey: "localHeavyModel") ?? "inkling-2-mini:26b-a5b-nvfp4"
        askBeforeDelegating = defaults.object(forKey: "askBeforeDelegating") as? Bool ?? false
        allowDelegateShell = defaults.bool(forKey: "allowDelegateShell")
        workspacePath = defaults.string(forKey: "workspacePath") ?? "~/FluxWorkspace"
        dictionary = defaults.data(forKey: "voiceDictionary").flatMap { try? JSONDecoder().decode(VoiceDictionary.self, from: $0) } ?? VoiceDictionary()
        persistentPill = defaults.object(forKey: "persistentPill") as? Bool ?? true
        instantNavigation = defaults.object(forKey: "instantNavigation") as? Bool ?? true
        expandedPill = defaults.bool(forKey: "expandedPill")
        taskMemory = defaults.object(forKey: "taskMemory") as? Bool ?? true
        pillPosition = defaults.data(forKey: "pillPosition").flatMap { try? JSONDecoder().decode(PillPosition.self, from: $0) }
        onlyMyVoice = defaults.bool(forKey: "onlyMyVoice")
        strictVoice = defaults.object(forKey: "strictVoice") as? Bool ?? true
        recognizer = SpeechRecognizer(rawValue: defaults.string(forKey: "recognizer") ?? "") ?? .cohere
        spokenLanguage = SpokenLanguage(rawValue: defaults.string(forKey: "spokenLanguage") ?? "")
            ?? (Locale.preferredLanguages.first?.hasPrefix("pt") == true ? .portuguese : .both)
        voicePT = defaults.string(forKey: "voicePT") ?? "pm_alex"
        voiceEN = defaults.string(forKey: "voiceEN") ?? "am_michael"
        speakReplies = defaults.object(forKey: "speakReplies") as? Bool ?? false
        // Memory works from the start and stays on this Mac. Records of the day, and anything that leaves, wait to be turned on.
        rememberThings = defaults.object(forKey: "rememberThings") as? Bool ?? true
        learnSkills = defaults.object(forKey: "learnSkills") as? Bool ?? true
        trackActivity = defaults.bool(forKey: "trackActivity")
        liveAwareness = defaults.bool(forKey: "liveAwareness")
        keepJournal = defaults.bool(forKey: "keepJournal")
        keepDiagnostics = defaults.bool(forKey: "keepDiagnostics")
        appleData = defaults.bool(forKey: "appleData")
        shareTelemetry = defaults.bool(forKey: "shareTelemetry")
        #if DEBUG
        // A test copy must never write into the real memory or journal.
        let vault = Paths.profile == nil ? "~/FluxVault" : Paths.supportDirectory.appendingPathComponent("Vault").path
        #else
        let vault = "~/FluxVault"
        #endif
        vaultPath = defaults.string(forKey: "vaultPath") ?? vault
        look = Look(rawValue: defaults.string(forKey: "look") ?? "") ?? .studio
        talkShortcut = defaults.data(forKey: "talkShortcut").flatMap { try? JSONDecoder().decode(TalkShortcut.self, from: $0) }
            ?? defaults.string(forKey: "talkHotkeyID").flatMap(TalkShortcut.migrating) ?? .standard
        showHUD = defaults.object(forKey: "showHUD") as? Bool ?? true
        userName = defaults.string(forKey: "userName") ?? ""
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
    }
}
