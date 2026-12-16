import AVFoundation

/// Captures the microphone only between `start()` and `stop()`, as 16 kHz mono samples.
final class Recorder: @unchecked Sendable {
    static let sampleRate = 16_000.0

    private var engine = AVAudioEngine()
    private var deviceWatch: NSObjectProtocol?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.sampleRate, channels: 1, interleaved: false)!
    private(set) var isRecording = false
    /// Counts recordings, so nothing left over from one ever touches the next.
    private(set) var session = 0

    /// Called on the audio thread with the current input loudness, 0…1.
    var onLevel: (@Sendable (Float) -> Void)?

    static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    #if DEBUG
    /// FLUX_MIC_FILES="a.wav,b.wav" stands in for the microphone: each time listening starts, the next file is "spoken"
    /// at normal speed after half a second, then faint noise. With FLUX_MIC_GAP=6 all of them are, six seconds apart, for a
    /// microphone that stays open. Tests the whole loop without any sound in the room.
    private static let script = ProcessInfo.processInfo.environment["FLUX_MIC_FILES"].map { $0.split(separator: ",").map(String.init) }
    nonisolated(unsafe) private static var scriptIndex = 0
    private var feeder: Task<Void, Never>?

    private func startScript(_ files: [String]) {
        let gap = ProcessInfo.processInfo.environment["FLUX_MIC_GAP"].flatMap(Double.init)
        var line = [Float](repeating: 0, count: 8_000)
        var endings: [(at: Int, name: String)] = []
        while Self.scriptIndex < files.count {
            let name = files[Self.scriptIndex]
            Self.scriptIndex += 1
            let speech = (try? Self.loadFile(URL(fileURLWithPath: name))) ?? []
            line += speech
            endings.append((line.count - (speech.count - 1 - (speech.lastIndex { abs($0) > 0.01 } ?? 0)), (name as NSString).lastPathComponent))
            guard let gap else { break }
            line += [Float](repeating: 0, count: Int(gap * Recorder.sampleRate))
        }
        session += 1
        isRecording = true
        feeder = Task.detached { [weak self] in
            let started = ContinuousClock.now
            var sent = 0
            while !Task.isCancelled {
                let due = Int((ContinuousClock.now - started) / .seconds(1) * Recorder.sampleRate)
                let chunk = (sent ..< max(sent, due)).map { ($0 < line.count ? line[$0] : 0) + Float.random(in: -0.0005 ... 0.0005) }
                sent = max(sent, due)
                while let next = endings.first, next.at <= sent {
                    endings.removeFirst()
                    print(String(format: "SAID %.3f %@", Date().timeIntervalSince1970 - Double(sent - next.at) / Recorder.sampleRate, next.name))
                    fflush(stdout)
                }
                self?.lock.withLock { self?.samples.append(contentsOf: chunk) }
                self?.onLevel?(Recorder.loudness(chunk))
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }
    #endif

    func start() throws {
        guard !isRecording else { return }
        #if DEBUG
        if let script = Self.script {
            lock.withLock { samples.removeAll(keepingCapacity: true) }
            startScript(script)
            return
        }
        #endif
        lock.withLock { samples.removeAll(keepingCapacity: true) }
        do {
            try open()
        } catch {
            // The engine remembers the old device's format; a new one asks the device again.
            renewEngine()
            try open()
        }
        session += 1
        isRecording = true
    }

    /// Starts the engine and taps the microphone. On failure nothing is left running.
    private func open() throws {
        watchDevice()
        do {
            try guarded {
                let input = engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    throw NSError(domain: "Flux", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone is available."])
                }
                try listen(to: input, as: format)
                try engine.start()
            }
        } catch {
            close()
            throw error
        }
    }

    private func close() {
        try? guarded {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    /// Taps `node`. A format the device no longer has makes AVAudioEngine raise an exception, caught here as an error.
    func listen(to node: AVAudioNode, as format: AVAudioFormat) throws {
        try guarded {
            node.removeTap(onBus: 0)
            node.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                self?.ingest(buffer)
            }
            node.engine?.prepare()
        }
    }

    /// Every call that touches the device goes through here, so an exception comes out as an ordinary error.
    private func guarded(_ work: () throws -> Void) throws {
        var failure: Error?
        try ExceptionBarrier.run {
            do { try work() } catch { failure = error }
        }
        if let failure { throw failure }
    }

    private func renewEngine() {
        if let deviceWatch { NotificationCenter.default.removeObserver(deviceWatch) }
        deviceWatch = nil
        engine = AVAudioEngine()
    }

    /// Bluetooth headsets switch mode when their microphone opens, and the engine stops itself when that happens.
    /// The engine posts this from its own thread and must not be replaced from there, hence the hop.
    private func watchDevice() {
        guard deviceWatch == nil else { return }
        deviceWatch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] note in
            let changed = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
            DispatchQueue.main.async {
                guard let self, changed == ObjectIdentifier(self.engine) else { return }
                self.deviceChanged()
            }
        }
    }

    #if DEBUG
    /// What the engine does on its own when a headset switches mode: stop, then say so.
    func simulateDeviceChange() {
        engine.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
    }
    #endif

    /// Moves to the device as it is now. What was already heard is kept, so a request survives the switch.
    private func deviceChanged() {
        Trace.note("microphone changed")
        close()
        renewEngine()
        if isRecording { reopen() }
    }

    /// A headset can take a few seconds to settle, so this keeps trying for as long as the recording lasts.
    private func reopen() {
        do {
            try open()
        } catch {
            Trace.note("microphone not ready: \(error.localizedDescription)")
            renewEngine()
            let current = session
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.isRecording, self.session == current else { return }
                self.reopen()
            }
        }
    }

    func stop() -> [Float] {
        guard isRecording else { return [] }
        #if DEBUG
        if let feeder {
            feeder.cancel()
            self.feeder = nil
            isRecording = false
            onLevel?(0)
            return lock.withLock { samples }
        }
        #endif
        close()
        isRecording = false
        onLevel?(0)
        return lock.withLock { samples }
    }

    /// Clear the completed recording once its consumer has taken the samples.
    func clearStoppedSamples() {
        guard !isRecording else { return }
        lock.withLock { samples.removeAll(keepingCapacity: false) }
    }

    /// Everything captured so far.
    var captured: [Float] { lock.withLock { samples } }

    /// What arrived after the first `index` samples, without copying the rest.
    func samples(from index: Int) -> [Float] {
        lock.withLock { index < samples.count ? Array(samples[index...]) : [] }
    }

    /// Whether the recording that had this number is still the one running.
    func isRecording(_ number: Int) -> Bool { isRecording && session == number }

    /// Forgets the first `count` samples, so an always-on microphone does not keep hours of sound.
    func discard(_ count: Int) {
        lock.withLock { samples.removeFirst(min(max(0, count), samples.count)) }
    }

    /// Converts one buffer from the microphone and appends it. Called on the audio thread.
    func ingest(_ buffer: AVAudioPCMBuffer) {
        // The format can change mid-request, when a Bluetooth headset switches mode.
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: target) }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let channel = out.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        lock.withLock { samples.append(contentsOf: chunk) }
        onLevel?(Recorder.loudness(chunk))
    }

    static func loudness(_ chunk: [Float]) -> Float {
        guard !chunk.isEmpty else { return 0 }
        let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count))
        return min(1, max(0, (20 * log10(max(rms, 1e-6)) + 55) / 50))
    }

    /// Reads any audio file into the format the recognizer wants. Used to replay a recorded command.
    static func loadFile(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: source)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target) else { return [] }
        let capacity = AVAudioFrameCount(Double(source.frameLength) * sampleRate / file.processingFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .endOfStream
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return source
        }
        if let error { throw error }
        guard let channel = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }
}
