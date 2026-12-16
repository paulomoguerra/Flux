import AVFoundation

/// Plays generated speech as it arrives and can be cut off mid-word.
@MainActor
final class Player {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private var pending = 0
    private var generation = 0

    var onLevel: (Float) -> Void = { _ in }
    var onPlayingChanged: (Bool) -> Void = { _ in }
    var isPlaying: Bool { pending > 0 }

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        #if DEBUG
        if ProcessInfo.processInfo.environment["FLUX_QUIET"] != nil { engine.mainMixerNode.outputVolume = 0 }
        #endif
    }

    func enqueue(_ samples: [Float]) {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?[0].update(from: source.baseAddress!, count: samples.count)
        }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return
        }
        let wasIdle = pending == 0
        pending += 1
        let current = generation
        scheduleLevels(for: samples, generation: current)
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.finished(generation: current) }
        }
        if !node.isPlaying { node.play() }
        if wasIdle { onPlayingChanged(true) }
    }

    func stop() {
        generation += 1
        node.stop()
        levelTask?.cancel()
        levelTask = nil
        levelQueue.removeAll()
        if pending > 0 {
            pending = 0
            onPlayingChanged(false)
        }
        onLevel(0)
    }

    /// Resolves once everything queued so far has been heard.
    func waitUntilSilent() async {
        while pending > 0 {
            try? await Task.sleep(for: .milliseconds(40))
            if Task.isCancelled { return }
        }
    }

    private func finished(generation: Int) {
        guard generation == self.generation, pending > 0 else { return }
        pending -= 1
        if pending == 0 {
            onLevel(0)
            onPlayingChanged(false)
        }
    }

    private var levelQueue: [(start: Date, levels: [Float])] = []
    private var levelTask: Task<Void, Never>?

    /// Drives the on-screen core from the samples about to be heard.
    private func scheduleLevels(for samples: [Float], generation: Int) {
        let window = 24_000 / 30
        var levels: [Float] = []
        var index = 0
        while index < samples.count {
            levels.append(Recorder.loudness(Array(samples[index..<min(samples.count, index + window)])))
            index += window
        }
        let lastEnd = levelQueue.last.map { $0.start.addingTimeInterval(Double($0.levels.count) / 30) } ?? Date()
        levelQueue.append((max(lastEnd, Date()), levels))
        guard levelTask == nil else { return }
        levelTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard generation == self.generation || !self.levelQueue.isEmpty else { break }
                let now = Date()
                self.levelQueue.removeAll { $0.start.addingTimeInterval(Double($0.levels.count) / 30) < now }
                guard let current = self.levelQueue.first, self.pending > 0 else { break }
                let frame = Int(now.timeIntervalSince(current.start) * 30)
                if frame >= 0, frame < current.levels.count { self.onLevel(current.levels[frame]) }
                try? await Task.sleep(for: .milliseconds(33))
            }
            self?.levelQueue.removeAll()
            self?.levelTask = nil
        }
    }
}
