import Foundation
import MLX
import MLXAudioCore
import MLXAudioCodecs
import MLXAudioSTT
import MLXAudioTTS
import MLXAudioVAD

/// Speech recognition and speech synthesis, both running on this Mac through MLX.
/// An actor, so the models are only ever touched from one place at a time.
actor SpeechEngine {
    static let voiceRepo = "mlx-community/Kokoro-82M-bf16"

    private var recognizer: (any STTGenerationModel)?
    private var recognizerRepo: String?
    private var voice: SpeechGenerationModel?
    private var secondOpinion: (any STTGenerationModel)?
    private let textProcessor = BrazilianTextProcessor()
    var speakerEncoder: EcapaSpeakerEncoder?
    private var detector: SileroVAD?
    private var turnDetector: SmartTurnModel?
    private var detectorState: SileroVADStreamingState?
    private var detectorPending: [Float] = []
    private var detectorPeak: Float = 0

    var isLoaded: Bool { recognizer != nil || voice != nil }

    private var loading: Task<Void, Error>?

    /// Warming up and the first request may ask at the same time; the second one waits instead of loading again.
    /// The recognizer is left out when macOS does the listening, and the voice when nothing is spoken.
    func load(recognizerRepo repo: String?, voice wantsVoice: Bool) async throws {
        while let loading { _ = try? await loading.value }
        let repo = repo == SpeechRecognizer.apple.rawValue ? nil : repo
        if repo == nil || (recognizer != nil && recognizerRepo == repo), !wantsVoice || voice != nil { return }
        let task = Task {
            defer { loading = nil }
            try await loadModels(recognizerRepo: repo, voice: wantsVoice)
        }
        loading = task
        try await task.value
    }

    private func loadModels(recognizerRepo repo: String?, voice wantsVoice: Bool) async throws {
        Memory.cacheLimit = 256 * 1024 * 1024
        if let repo, recognizer == nil || recognizerRepo != repo {
            recognizer = try await STT.loadModel(modelRepo: repo)
            recognizerRepo = repo
        }
        if wantsVoice, voice == nil {
            try await textProcessor.prepare()
            voice = try await TTS.loadModel(modelRepo: Self.voiceRepo, textProcessor: textProcessor)
        }
    }

    func unload() {
        speakerEncoder = nil
        recognizer = nil
        recognizerRepo = nil
        secondOpinion = nil
        voice = nil
        detector = nil
        turnDetector = nil
        detectorState = nil
        Memory.clearCache()
    }

    /// `language` ("pt" or "en") is the language the person speaks, or nil to let the recognizer guess.
    /// A guess goes wrong easily on a short clip or an accent; then Whisper gets a second try.
    func transcribe(_ samples: [Float], recognizerRepo repo: String, language: String? = nil) async throws -> String {
        if repo == SpeechRecognizer.apple.rawValue {
            let hints = await AppSettings.shared.recognitionHints
            return try await LiveEar.transcribe(samples, language: language, hints: hints)
        }
        try await load(recognizerRepo: repo, voice: false)
        guard let recognizer else { return "" }
        let audio = MLXArray(Self.leveled(samples))
        // A spoken command has at most a few words a second. The cap stops Whisper looping on one word in noise.
        let parameters = STTGenerateParameters(maxTokens: 40 + samples.count / 1600,
                                               language: language.map { SpeechRecognizer.code(for: $0, repo: repo) })
        let text = recognizer.generate(audio: audio, generationParameters: parameters).text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard language == nil, Self.looksForeign(text) || Self.forceSecondOpinion, repo != SpeechRecognizer.whisperTurbo.rawValue else { return text }

        if secondOpinion == nil {
            secondOpinion = try? await STT.loadModel(modelRepo: SpeechRecognizer.whisperTurbo.rawValue)
        }
        guard let secondOpinion else { return text }
        let retry = secondOpinion.generate(audio: audio, generationParameters: nil).text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.looksForeign(retry) ? "" : retry
    }

    /// Whisper's reading of a whole sentence in whatever mix of languages it is, or nil when it has none.
    func hearAgain(_ samples: [Float]) async -> String? {
        let seconds = Double(samples.count) / Recorder.sampleRate
        guard seconds > 0.4, seconds < 60 else { return nil }
        func isReady() -> Bool { recognizer != nil && recognizerRepo == SecondEar.repo }
        // The first time it has to be downloaded. Nobody waits for that: the sentence goes on as macOS wrote it.
        if !isReady() {
            Task { try? await load(recognizerRepo: SecondEar.repo, voice: false) }
            let deadline = ContinuousClock.now + .seconds(3)
            while !isReady(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(40)) }
            guard isReady() else { return nil }
        }
        return try? await transcribe(samples, recognizerRepo: SecondEar.repo)
    }

    /// A low-set or distant microphone gives recognizers a faint signal, and they miss words in it.
    /// Raises quiet audio until its loudest point is near full scale, at most twelvefold.
    static func leveled(_ samples: [Float]) -> [Float] {
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 1e-3, !skipLeveling else { return samples }
        let gain = min(12, 0.9 / peak)
        return gain > 1.05 ? samples.map { $0 * gain } : samples
    }

    /// True when the text has letters outside the Latin alphabet, which Portuguese and English never do.
    static func looksForeign(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x024F }
    }

    #if DEBUG
    private static let skipLeveling = ProcessInfo.processInfo.environment["FLUX_NO_LEVEL"] == "1"
    private static let forceSecondOpinion = ProcessInfo.processInfo.environment["FLUX_SECOND_OPINION"] == "1"
    #else
    private static let skipLeveling = false
    private static let forceSecondOpinion = false
    #endif

    /// Synthesizes one sentence. The voice id's first letter picks the language (p = Portuguese, a/b = English).
    func synthesize(_ text: String, voice voiceID: String) async throws -> [Float] {
        try await load(recognizerRepo: nil, voice: true)
        guard let voice else { return [] }
        let audio = try await voice.generate(
            text: text, voice: voiceID, refAudio: nil, refText: nil,
            language: voiceID.hasPrefix("p") ? "pt-br" : nil, generationParameters: nil)
        return audio.asArray(Float.self)
    }

    private var detectorSession = 0

    /// Loads the voice detector if needed and starts a fresh listening session. Returns its number for `voiceChances`.
    func startVoiceDetection() async throws -> Int {
        if detector == nil { detector = try await SileroVAD.fromPretrained("mlx-community/silero-vad") }
        loadTurnDetectorInBackground()
        detectorSession += 1
        detectorState = nil
        detectorPending = []
        detectorPeak = 0
        return detectorSession
    }

    /// For each 32 ms of new audio, the chance that someone is speaking in it. Leftover samples wait for the next call.
    /// Nothing in here suspends, so calls cannot interleave; audio from an older session is ignored.
    func voiceChances(_ samples: [Float], session: Int) throws -> [Float] {
        guard session == detectorSession, let detector else { return [] }
        detectorPending += samples
        var chances: [Float] = []
        var offset = 0
        while detectorPending.count - offset >= Endpointer.chunk {
            // The detector misses a voice that reaches a low-set microphone faintly, so quiet input is raised
            // up to eightfold first. The gain falls at once when loud sound arrives, so nothing clips.
            let samples = detectorPending[offset ..< offset + Endpointer.chunk]
            detectorPeak = max(samples.reduce(0) { max($0, abs($1)) }, detectorPeak * 0.97)
            let gain = min(8, 0.3 / max(detectorPeak, 1e-4))
            let chunk = MLXArray(samples.map { max(-1, min(1, $0 * gain)) })
            let state = try detectorState ?? detector.initialState(sampleRate: Int(Recorder.sampleRate))
            let (chance, next) = try detector.feed(chunk: chunk, state: state, sampleRate: Int(Recorder.sampleRate))
            detectorState = next
            chances.append(chance.item(Float.self))
            offset += Endpointer.chunk
        }
        detectorPending.removeFirst(offset)
        return chances
    }

    private var turnDetectorAttempt = Date.distantPast

    /// Listening never waits for the turn detector: until it is ready, a longer pause ends a request.
    private func loadTurnDetectorInBackground() {
        guard turnDetector == nil, Date().timeIntervalSince(turnDetectorAttempt) > 300 else { return }
        turnDetectorAttempt = Date()
        Task {
            let model = try? await SmartTurnModel.fromPretrained("mlx-community/smart-turn-v3")
            self.installTurnDetector(model)
        }
    }

    private func installTurnDetector(_ model: SmartTurnModel?) {
        if let model { turnDetector = model }
    }

    /// Whether the speaker sounds finished, judged from intonation and words by Smart Turn (about 70 ms).
    /// Nil when the model is not available; the caller then waits for a longer pause instead.
    func turnIsComplete(_ samples: [Float]) -> Bool? {
        guard let turnDetector else { return nil }
        let audio = MLXArray(Self.leveled(Array(samples.suffix(8 * 16_000))))
        guard let result = try? turnDetector.predictEndpoint(audio, sampleRate: 16_000, threshold: 0.5) else { return nil }
        Trace.note(String(format: "turn detector: %.2f", result.probability))
        return result.prediction == 1
    }

    /// Runs one silent synthesis per language so the first real reply does not pay the warm-up cost. No voices, no synthesis.
    func warmUp(voices: [String], recognizerRepo repo: String) async {
        for id in voices {
            _ = try? await synthesize(id.hasPrefix("p") ? "Olá." : "Hello.", voice: id)
        }
        guard repo != SpeechRecognizer.apple.rawValue else { return }
        _ = try? await transcribe([Float](repeating: 0, count: 16_000), recognizerRepo: repo)
    }
}
