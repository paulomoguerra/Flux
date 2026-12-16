import AVFoundation
import Testing
@testable import Flux

@Suite struct RecorderTests {
    /// What a MacBook microphone delivers: 48 kHz, here in stereo, in small buffers.
    private func tone(seconds: Double, sampleRate: Double, channels: AVAudioChannelCount, chunk: Int) -> (AVAudioFormat, [AVAudioPCMBuffer]) {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false)!
        var buffers: [AVAudioPCMBuffer] = []
        let total = Int(seconds * sampleRate)
        var written = 0
        while written < total {
            let count = min(chunk, total - written)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0..<Int(channels) {
                let data = buffer.floatChannelData![channel]
                for frame in 0..<count {
                    data[frame] = 0.4 * sin(Float(2 * Double.pi * 440 * Double(written + frame) / sampleRate))
                }
            }
            buffers.append(buffer)
            written += count
        }
        return (format, buffers)
    }

    @Test(arguments: [(48_000.0, AVAudioChannelCount(2)), (44_100.0, AVAudioChannelCount(1)), (16_000.0, AVAudioChannelCount(1))])
    func microphoneAudioBecomesSixteenKilohertzMono(sampleRate: Double, channels: AVAudioChannelCount) {
        let recorder = Recorder()
        let (_, buffers) = tone(seconds: 1, sampleRate: sampleRate, channels: channels, chunk: 2048)
        for buffer in buffers { recorder.ingest(buffer) }
        let samples = recorder.captured
        #expect(abs(samples.count - 16_000) < 400)
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.2 && peak < 0.6)
        #expect(Recorder.loudness(samples) > 0.5)
    }

    /// AirPods drop from 48 to 24 kHz when their microphone opens. What was said before the switch must stay, at the right speed.
    @Test func aRateChangeMidRequestKeepsBothHalves() {
        let recorder = Recorder()
        for rate in [48_000.0, 24_000.0] {
            for buffer in tone(seconds: 1, sampleRate: rate, channels: 1, chunk: 2048).1 { recorder.ingest(buffer) }
        }
        #expect(abs(recorder.captured.count - 32_000) < 800)
    }

    /// The crash of 15/12/2026: the tap asked for the headset's old rate and AVAudioEngine raised an exception.
    /// Creating the input node alone can prompt for mic access on a fresh install.
    /// Exercise the hardware path only where the test app already has permission.
    @Test(.enabled(if: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized))
    func aStaleFormatIsAnErrorNotACrash() throws {
        let engine = AVAudioEngine()
        let hardware = engine.inputNode.outputFormat(forBus: 0)
        try #require(hardware.sampleRate > 0, "needs a microphone")
        let stale = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate == 24_000 ? 48_000 : 24_000, channels: hardware.channelCount)!
        let recorder = Recorder()
        #expect(throws: (any Error).self) { try recorder.listen(to: engine.inputNode, as: stale) }
        #expect(throws: Never.self) { try recorder.listen(to: engine.inputNode, as: hardware) }
    }

    /// Opens the real microphone for about two seconds. Run with TEST_RUNNER_FLUX_REAL_MIC=1.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FLUX_REAL_MIC"] != nil))
    func recordingGoesOnAfterTheDeviceChanges() async throws {
        let recorder = Recorder()
        for round in 1 ... 2 {
            try recorder.start()
            try await Task.sleep(for: .seconds(0.6))
            let before = recorder.captured.count
            #expect(before > 4_000, "round \(round)")
            recorder.simulateDeviceChange()
            // The device takes about half a second to open again.
            let deadline = ContinuousClock.now + .seconds(3)
            while recorder.captured.count < before + 6_000, .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            #expect(recorder.stop().count >= before + 6_000, "round \(round)")
        }
    }

    @Test func loudnessGoesFromSilenceToFullScale() {
        #expect(Recorder.loudness([Float](repeating: 0, count: 800)) == 0)
        #expect(Recorder.loudness([Float](repeating: 1, count: 800)) == 1)
        #expect(Recorder.loudness([]) == 0)
    }
}

@Suite struct TranscriptCheckTests {
    @Test(arguments: ["Киорас.", "Подосення.", "こんにちは", "Que horas são? да"])
    func otherAlphabetsAreSpotted(text: String) {
        #expect(SpeechEngine.looksForeign(text))
    }

    @Test(arguments: ["Que horas são?", "São Paulo, coração, ação, pé, à noite", "What's the weather?", "Æsop naïve café 123", ""])
    func portugueseAndEnglishPass(text: String) {
        #expect(!SpeechEngine.looksForeign(text))
    }
}
