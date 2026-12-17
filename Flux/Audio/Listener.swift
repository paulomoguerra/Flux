import Foundation

/// Listens with the live recognizer. Two ways in: `hold` while the talk key is down, and `listen` for always on,
/// where a voice detector finds each request and the microphone never closes between them.
@MainActor
final class Listener {
    enum Event {
        case voice
        /// What has been understood so far of the request being spoken.
        case words(String)
        /// A whole request, and when its last sound was heard.
        case request(SecondEar.Reading, endedAt: Date)
        case failed(String)
    }

    private let recorder: Recorder
    private let speech: SpeechEngine
    /// Asked at the end of each sentence, so a change in Settings counts from the next one.
    var hearsTwice: @MainActor () -> Bool = { false }

    /// A recognizer and the line its words come out on. Each recording has its own, so two never mix.
    private struct Ear {
        let live: LiveEar
        let relay: WordRelay
    }
    private var ready: Task<Ear, Error>?
    private var readyFor = ""
    private var preparedWords: [VoiceDictionary.Entry] = []

    init(recorder: Recorder, speech: SpeechEngine) {
        self.recorder = recorder
        self.speech = speech
    }

    /// The sentence as macOS wrote it and, when that is worth it, as Whisper hears it.
    func reading(_ words: String, of samples: [Float]) async -> SecondEar.Reading {
        guard hearsTwice(), SecondEar.isNeeded(after: words) else { return .init(text: words) }
        let second = await speech.hearAgain(samples)
        Trace.mark("heard again: \(second ?? "nothing")")
        return SecondEar.choose(words, second.map(HandsFree.restoringName))
    }

    private static func open(_ language: String?) async throws -> Ear {
        let relay = WordRelay()
        return Ear(live: try await LiveEar.open(language: language, hints: AppSettings.shared.recognitionHints) { relay.heard($0) }, relay: relay)
    }

    /// Opens the recognizer ahead of time, so the first words are not waiting for it.
    func prepare(language: String?) {
        let words = AppSettings.shared.dictionary.entries
        guard ready == nil || readyFor != (language ?? "") || preparedWords != words else { return }
        preparedWords = words
        if let ready { Task { try? await ready.value.live.cancel() } }
        readyFor = language ?? ""
        ready = Task { try await Self.open(language) }
    }

    private func takeEar(language: String?) async throws -> Ear {
        prepare(language: language)
        let task = ready!
        ready = nil
        // One opened long ago may have failed for a reason that is gone, such as being offline.
        do { return try await task.value } catch { return try await Self.open(language) }
    }

    // MARK: - While the key is held

    private final class Hold {
        var read = 0
        var ear: Task<Ear?, Never>!
    }
    private var hold: Hold?

    /// Call right after the recorder has started.
    func holdStarted(language: String?, onWords: @escaping @MainActor (String) -> Void) {
        let mine = Hold(), number = recorder.session
        hold = mine
        mine.ear = Task { [weak self] in
            guard let self, let ear = try? await self.takeEar(language: language) else { return nil }
            ear.relay.sink = { words in Task { @MainActor in onWords(HandsFree.restoringName(words)) } }
            while self.recorder.isRecording(number), !Task.isCancelled {
                let fresh = self.recorder.samples(from: mine.read)
                // Read and number are checked together: another recording's sound must never be taken for this one's.
                guard self.recorder.isRecording(number) else { break }
                mine.read += fresh.count
                await ear.live.feed(fresh)
                try? await Task.sleep(for: .milliseconds(20))
            }
            return ear
        }
    }

    /// The key is up and the recorder has stopped, giving `samples`. Returns what was said, or nil when the recognizer failed.
    func holdEnded(_ samples: [Float], language: String?) async -> String? {
        guard let mine = hold else { return nil }
        hold = nil
        guard let ear = await mine.ear.value else { return nil }
        if mine.read < samples.count { await ear.live.feed(Array(samples[mine.read...])) }
        let words = HandsFree.restoringName(await ear.live.finish())
        ear.relay.sink = nil
        prepare(language: language)
        return await ear.live.isBroken ? nil : words
    }

    func holdCancelled(language: String?) {
        guard let mine = hold else { return }
        hold = nil
        mine.ear.cancel()
        Task {
            let ear = await mine.ear.value
            ear?.relay.sink = nil
            await ear?.live.cancel()
            prepare(language: language)
        }
    }

    // MARK: - Always on

    /// Runs until cancelled or `isOpen` says the microphone must close. The recorder is started and stopped in here.
    /// `keepsUnfinished` tells whether a sentence cut short by that closing still counts; a muted one does not.
    func listen(language: @escaping @MainActor () -> String?, isOpen: @escaping @MainActor () -> Bool, keepsUnfinished: @escaping @MainActor () -> Bool,
                on event: @escaping @MainActor (Event) -> Void) async {
        let session: Int
        do {
            session = try await speech.startVoiceDetection()
            guard !Task.isCancelled, isOpen(), !recorder.isRecording else { return }
            try await startRecorder(isOpen)
        } catch {
            if !Task.isCancelled { event(.failed(error.localizedDescription)) }
            return
        }
        guard recorder.isRecording else { return }
        let number = recorder.session
        // The recorder may belong to someone else by the time this ends: a key held right after the session closed.
        defer { if recorder.isRecording(number) { _ = recorder.stop() } }
        prepare(language: language())
        Trace.note("listening")

        var endpointer = Endpointer()
        var ear: Ear?
        var read = 0            // sound the detector has seen
        var given = 0           // sound the recognizer has been given
        var began = 0           // where the request being spoken starts
        var asked = 0.0
        var afterPause: Int?
        var settled: Settled?
        var lastSound = ContinuousClock.now

        /// Closes the words of `ear` and reports them. If the recognizer broke, the sound itself is read again.
        func report(_ current: Ear, endedAt: Date) async {
            current.relay.sink = nil
            // Taken now: the microphone stays open, and what comes next is not part of this sentence.
            let sound = recorder.isRecording(number) ? Array(recorder.samples(from: began).prefix(max(0, read - began))) : []
            var text = await current.live.finish()
            if await current.live.isBroken, recorder.isRecording(number) {
                if !sound.isEmpty { text = (try? await LiveEar.transcribe(sound, language: language(), hints: AppSettings.shared.recognitionHints)) ?? text }
            }
            if let afterPause, afterPause < read, let expected = HandsFree.uncertainScroll(text),
               recorder.isRecording(number), !Task.isCancelled, keepsUnfinished() {
                let tail = Array(recorder.samples(from: afterPause).prefix(read - afterPause))
                if let retry = try? await LiveEar.transcribe(tail, language: language(), hints: AppSettings.shared.recognitionHints),
                   QuickCommand.parse(retry, apps: { _ in nil }) == expected {
                    Trace.mark("scroll confirmed after pause: \(retry)")
                    text = retry
                }
            }
            guard !Task.isCancelled, keepsUnfinished() else { return }
            text = HandsFree.restoringName(text)
            Trace.start("voice stopped", since: endedAt)
            Trace.mark("understood: \(text)")
            guard !text.isEmpty else { return event(.words("")) }
            let reading = await reading(text, of: sound)
            guard !Task.isCancelled, keepsUnfinished() else { return }
            event(.request(reading, endedAt: endedAt))
        }

        while !Task.isCancelled, recorder.isRecording(number), isOpen() {
            try? await Task.sleep(for: .milliseconds(endpointer.inSpeech ? 20 : 40))
            guard !Task.isCancelled, recorder.isRecording(number), isOpen() else { break }
            let fresh = recorder.samples(from: read)
            read += fresh.count
            guard let chances = try? await speech.voiceChances(fresh, session: session) else {
                event(.failed("the voice detector stopped"))
                return
            }
            guard !Task.isCancelled, recorder.isRecording(number), isOpen() else { break }
            // No sound at all for two seconds means the microphone changed: keep what was said and start over.
            if !chances.isEmpty { lastSound = .now } else if ContinuousClock.now - lastSound > .seconds(2) { break }

            let wasTalking = endpointer.inSpeech
            let previousQuiet = endpointer.quietSeconds
            let timedOut = endpointer.feed(chances)
            if previousQuiet >= 0.16, endpointer.inSpeech, endpointer.quietSeconds < previousQuiet {
                afterPause = max(began, read - fresh.count - Int(0.16 * Recorder.sampleRate))
            }
            // A whole short request can arrive in one piece when the Mac is busy, so its end counts as a start too.
            if ear == nil, endpointer.inSpeech || timedOut != nil {
                Trace.note("voice started")
                event(.voice)
                asked = 0
                // The recognizer gets nothing while the room is quiet, and a little from before the voice was noticed.
                given = max(given, (timedOut?.lowerBound).map { min($0, read) } ?? read - Int((Endpointer.preRoll + 0.3) * Recorder.sampleRate))
                began = given
                afterPause = nil
                do { ear = try await takeEar(language: language()) } catch {
                    event(.failed(error.localizedDescription))
                    return
                }
                if let relay = ear?.relay {
                    relay.sink = { [weak relay] words in
                        Task { @MainActor in
                            guard relay?.sink != nil, self.recorder.isRecording(number), isOpen() else { return }
                            event(.words(HandsFree.restoringName(words)))
                        }
                    }
                }
                guard !Task.isCancelled, recorder.isRecording(number) else { break }
            }
            guard let current = ear else {
                // Quiet rooms would otherwise pile up sound for hours.
                if read > Int(30 * Recorder.sampleRate) {
                    let drop = read - Int(3 * Recorder.sampleRate)
                    recorder.discard(drop)
                    read -= drop
                    given = max(0, given - drop)
                }
                continue
            }
            // Feed exactly the samples that the endpoint detector saw. Audio arriving during
            // recognition belongs to the next iteration, never to two adjacent requests.
            let sound = given == read - fresh.count ? fresh : Array(recorder.samples(from: given).prefix(read - given))
            given = read
            await current.live.feed(sound)

            var ended = timedOut != nil
            let quiet = endpointer.quietSeconds
            if !ended, endpointer.inSpeech {
                if quiet < asked { asked = 0; settled?.abandoned = true; settled = nil }
                // Start judging intonation one detector frame earlier. A hesitant ending gets
                // another chance without shortening the pause allowed for unfinished sentences.
                if settled == nil, quiet >= 0.18, asked < 0.18 || (quiet >= 0.35 && asked < 0.35) || (quiet >= 0.55 && asked < 0.55) {
                    asked = quiet
                    // The recognizer closes its words only while sound keeps coming, so this runs beside the feeding.
                    let answer = Settled()
                    settled = answer
                    let recent = recorder.samples(from: max(0, read - Int(8 * Recorder.sampleRate)))
                    let lateEnough = quiet >= 0.55
                    Task {
                        // Closing the words in the middle of one splits it ("saf Safari"), so a short gap is first judged by
                        // how it sounds; only a likely end is closed.
                        let soundsOver = await speech.turnIsComplete(recent)
                        guard !answer.abandoned, !Task.isCancelled, recorder.isRecording(number), isOpen(),
                              soundsOver != false || lateEnough else { return answer.ended = false }
                        switch HandsFree.ending(of: HandsFree.restoringName(await current.live.settle())) {
                        case .complete: answer.ended = true
                        case .dangling: answer.ended = false
                        case .unclear: answer.ended = soundsOver == true
                        }
                    }
                }
                if let answer = settled, let verdict = answer.ended {
                    settled = nil
                    // Talking again in the meantime means it was only a pause.
                    ended = verdict && quiet >= 0.2
                    if ended { _ = endpointer.finish() }
                }
            } else if wasTalking, !endpointer.inSpeech, !ended {
                ended = true       // a cough: too short to be a request
            }
            guard ended else { continue }

            ear = nil
            settled?.abandoned = true
            settled = nil
            await report(current, endedAt: Date().addingTimeInterval(-max(quiet, asked)))
            prepare(language: language())
            guard !Task.isCancelled, recorder.isRecording(number), isOpen() else { break }
            // What was heard is done with; the sound since then stays for the next request.
            recorder.discard(read)
            given = 0
            read = 0
            began = 0
            endpointer = Endpointer()
        }
        settled?.abandoned = true
        guard let unfinished = ear else { return }
        if !Task.isCancelled, keepsUnfinished() {
            await report(unfinished, endedAt: Date())
        } else {
            unfinished.relay.sink = nil
            await unfinished.live.cancel()
        }
    }

    /// A headset that just connected can refuse the first try, so a few are made before giving up.
    private func startRecorder(_ isOpen: @MainActor () -> Bool) async throws {
        for attempt in 1 ... 5 {
            do { return try recorder.start() } catch {
                guard attempt < 5 else { throw error }
                try await Task.sleep(for: .milliseconds(400))
                guard isOpen(), !recorder.isRecording else { return }
            }
        }
    }
}

/// The answer to "was that all?", when it comes.
@MainActor
private final class Settled {
    var ended: Bool?
    var abandoned = false
}

/// Passes words from the recognizer's thread to whoever is listening now.
private final class WordRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var current: (@Sendable (String) -> Void)?
    var sink: (@Sendable (String) -> Void)? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
    func heard(_ words: String) { sink?(words) }
}
