import AVFoundation
import Speech

/// Apple's on-device recognizer, which writes while you speak. One of these lives for one stretch of listening.
/// Feed it sound as it arrives; `settle` closes the words said so far in about 50 ms.
actor LiveEar {
    enum Problem: LocalizedError {
        case unavailable(String), broken
        var errorDescription: String? {
            switch self {
            case .unavailable(let language): "macOS has no speech recognition for \(language)."
            case .broken: "The speech recognition in macOS stopped."
            }
        }
    }

    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let converter: AVAudioConverter?
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let onWords: @Sendable (String) -> Void
    private var reading: Task<Void, Never>?
    private var fed = 0.0

    /// Words by the stretch of sound they cover. A later guess replaces the guesses it overlaps; a final one stays.
    private struct Piece { var start: Double; var end: Double; var text: String; var final: Bool }
    private var pieces: [Piece] = []
    private var settledThrough = 0.0

    static func locale(for language: String?) -> Locale {
        switch language {
        case "pt": Locale(identifier: "pt_BR")
        case "en": Locale(identifier: "en_US")
        default: Locale(identifier: Locale.preferredLanguages.first?.hasPrefix("pt") == true ? "pt_BR" : "en_US")
        }
    }

    /// `hints` are names likely to be said, such as the apps on this Mac.
    static func open(language: String?, hints: [String], onWords: @escaping @Sendable (String) -> Void) async throws -> LiveEar {
        let wanted = locale(for: language)
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw Problem.unavailable(wanted.localizedString(forIdentifier: wanted.identifier) ?? wanted.identifier)
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
        // The language may be supported and not yet on this Mac; macOS then downloads it once.
        if await !SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
            try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Problem.unavailable(locale.identifier)
        }
        // Kept loaded between stretches: loading it again each time would cost the first words.
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let context = AnalysisContext()
        context.contextualStrings[.general] = hints
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let ear = LiveEar(transcriber: transcriber, analyzer: analyzer, format: format, input: input, onWords: onWords)
        try await analyzer.start(inputSequence: stream)
        await ear.read()
        return ear
    }

    private init(transcriber: SpeechTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
                 onWords: @escaping @Sendable (String) -> Void) {
        self.transcriber = transcriber
        self.analyzer = analyzer
        self.format = format
        self.input = input
        self.onWords = onWords
        converter = AVAudioConverter(from: Self.heard, to: format)
    }

    private static let heard = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.sampleRate, channels: 1, interleaved: false)!

    private func read() {
        let results = transcriber.results
        reading = Task { [weak self] in
            do {
                for try await result in results {
                    await self?.take(start: result.range.start.seconds, end: result.range.end.seconds, text: String(result.text.characters),
                                     final: result.isFinal, finalThrough: result.resultsFinalizationTime.seconds)
                }
            } catch { await self?.broke() }
        }
    }

    /// The recognizer gave up; what it had written so far may not be all that was said.
    private(set) var isBroken = false
    private func broke() { isBroken = true }

    private var finalThrough = 0.0

    private func take(start: Double, end: Double, text: String, final: Bool, finalThrough: Double) {
        if finalThrough.isFinite { self.finalThrough = max(self.finalThrough, finalThrough) }
        if final { self.finalThrough = max(self.finalThrough, end) }
        guard start.isFinite, end.isFinite, end > settledThrough + 0.001 else { return }
        guard !pieces.contains(where: { $0.final && $0.start < end - 0.001 && $0.end > start + 0.001 }) else { return }
        pieces.removeAll { !$0.final && $0.start < end && $0.end > start }
        pieces.append(Piece(start: start, end: end, text: text, final: final))
        pieces.sort { $0.start < $1.start }
        onWords(words)
    }

    /// What has been heard since the last `clear`.
    var words: String {
        pieces.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 16 kHz mono sound, in order.
    func feed(_ samples: [Float]) {
        guard !samples.isEmpty, let converter, let source = AVAudioPCMBuffer(pcmFormat: Self.heard, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        source.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let capacity = AVAudioFrameCount(Double(samples.count) * format.sampleRate / Recorder.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return source
        }
        guard error == nil, out.frameLength > 0 else { return }
        fed += Double(out.frameLength) / format.sampleRate
        input.yield(AnalyzerInput(buffer: out))
    }

    /// Turns the guesses so far into final words and returns them. Listening goes on.
    func settle() async -> String {
        let target = fed
        guard (try? await analyzer.finalize(through: nil)) != nil else { return words }
        // The last words arrive a moment after the call returns.
        let deadline = ContinuousClock.now + .milliseconds(400)
        while ContinuousClock.now < deadline, !Task.isCancelled, finalThrough < target - 0.15 || pieces.contains(where: { !$0.final }) {
            try? await Task.sleep(for: .milliseconds(8))
        }
        return words
    }

    /// The words so far belong to a request that was taken; what comes next starts clean.
    func clear() {
        settledThrough = max(settledThrough, pieces.last?.end ?? 0)
        pieces = []
    }

    /// Ends this stretch and returns everything heard since the last `clear`.
    func finish() async -> String {
        input.finish()
        do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch {
            isBroken = true
            await analyzer.cancelAndFinishNow()
        }
        await reading?.value
        return words
    }

    func cancel() async {
        input.finish()
        reading?.cancel()
        await analyzer.cancelAndFinishNow()
    }

    /// A recording in one go, for comparing recognizers.
    static func transcribe(_ samples: [Float], language: String?, hints: [String] = []) async throws -> String {
        let ear = try await open(language: language, hints: hints) { _ in }
        var at = 0
        while at < samples.count {
            let end = min(samples.count, at + 1600)
            await ear.feed(Array(samples[at..<end]))
            at = end
        }
        let words = await ear.finish()
        if words.isEmpty, await ear.isBroken { throw Problem.broken }
        return words
    }
}
