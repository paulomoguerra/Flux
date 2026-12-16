import AVFoundation
import Foundation
import Observation

/// Enrollment and verification share the same encoder, but samples recorded in Settings
/// are never connected to command handling. A missing or unreadable template fails closed.
@MainActor @Observable
final class VoiceOwner {
    enum Stage: Equatable { case ready, preparing, recording, analyzing, matched, rejected, saved, failed }
    private(set) var stage: Stage = .ready
    private(set) var reads = 0
    private(set) var level: Float = 0
    private(set) var remaining = 0
    private(set) var problem = ""
    private(set) var hasProfile = false
    private(set) var settingUp = false
    private(set) var testing = false
    private(set) var rejectedAt: Date?
    @ObservationIgnored private var profile: SpeakerProfile?
    @ObservationIgnored private var pending: [[Float]] = []
    @ObservationIgnored private let store = VoiceProfileStore.current
    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    var busy: Bool { [.preparing, .recording, .analyzing].contains(stage) }

    func restore() {
        do {
            profile = try store.load()
            hasProfile = profile != nil
        } catch {
            profile = nil
            hasProfile = false
        }
    }

    func permits(_ audio: [Float], engine: SpeechEngine, strict: Bool) async throws -> Bool {
        if profile == nil { restore() }
        guard let profile else { throw SpeakerProfile.Problem.missingProfile }
        let ticket = generation
        let vectors: [[Float]]
        do {
            vectors = try await engine.speakerVectors(audio)
        } catch SpeakerProfile.Problem.tooShort {
            rejectedAt = Date()
            return false
        } catch SpeakerProfile.Problem.unusable {
            rejectedAt = Date()
            return false
        }
        try Task.checkCancellation()
        guard generation == ticket, !settingUp else { throw CancellationError() }
        let accepted = profile.accepts(vectors, strict: strict)
        rejectedAt = accepted ? nil : Date()
        return accepted
    }

    func begin(test: Bool) {
        close()
        restore()
        testing = test
        settingUp = true
        stage = .ready
        problem = ""
    }

    func close() {
        generation += 1
        task?.cancel()
        task = nil
        stopMicrophone()
        pending.removeAll()
        reads = 0
        settingUp = false
        rejectedAt = nil
    }

    func erase(settings: AppSettings) {
        close()
        do {
            try store.delete()
            profile = nil
            hasProfile = false
            settings.onlyMyVoice = false
            problem = ""
        } catch {
            problem = settings.spokenLanguage == .english ? "Could not remove the profile from Keychain." : "Não consegui apagar o perfil das Chaves do Mac."
        }
    }

    private func stopMicrophone() {
        if recorder.isRecording { _ = recorder.stop() }
        recorder.clearStoppedSamples()
        recorder.onLevel = nil
        level = 0
        remaining = 0
    }

    func record(engine: SpeechEngine, settings: AppSettings, pt: Bool) {
        guard settingUp, !busy, stage != .saved else { return }
        generation += 1
        let ticket = generation
        problem = ""
        stage = .preparing
        Diagnostics.record(.enrollment, .started, operation: testing ? "voice" : "profile", count: reads)
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == ticket { stopMicrophone() } }
            do {
                if Recorder.permission == .notDetermined { _ = await Recorder.requestPermission() }
                guard Recorder.permission == .authorized else {
                    problem = pt ? "Permita o microfone ao Flux nos Ajustes do Sistema." : "Allow microphone access in System Settings."
                    stage = .failed
                    return
                }
                try await engine.prepareSpeaker()
                try Task.checkCancellation()
                guard ticket == generation, settingUp else { return }
                recorder.onLevel = { [weak self] volume in
                    Task { @MainActor in
                        if let self, self.generation == ticket, self.stage == .recording { self.level = volume }
                    }
                }
                try recorder.start()
                stage = .recording
                for second in (1...(testing ? 4 : 6)).reversed() {
                    remaining = second
                    try await Task.sleep(for: .seconds(1))
                }
                guard generation == ticket else { return }
                let audio = recorder.stop()
                stopMicrophone()
                stage = .analyzing
                let vectors = try await engine.speakerVectors(audio, enrolling: !testing)
                try Task.checkCancellation()
                guard generation == ticket, settingUp else { return }
                if testing {
                    guard let profile else { throw SpeakerProfile.Problem.missingProfile }
                    stage = profile.accepts(vectors, strict: settings.strictVoice) ? .matched : .rejected
                    return
                }
                guard let candidate = vectors.first else { throw SpeakerProfile.Problem.unusable }
                try SpeakerProfile.validate(candidate, against: pending)
                let readings = pending + [candidate]
                if readings.count < 3 {
                    pending = readings
                    reads = pending.count
                    stage = .ready
                    return
                }
                let enrolled = try SpeakerProfile(readings)
                try store.save(enrolled)
                profile = enrolled
                pending.removeAll()
                reads = 3
                hasProfile = true
                settings.onlyMyVoice = true
                stage = .saved
                Diagnostics.record(.enrollment, .ok, operation: "profile", count: reads)
            } catch {
                guard !Task.isCancelled, generation == ticket else { return }
                stage = .failed
                Diagnostics.record(.enrollment, .failed, operation: "profile", count: reads)
                switch error {
                case SpeakerProfile.Problem.tooShort, SpeakerProfile.Problem.unusable:
                    problem = pt ? "Ouvi pouca fala. Leia a frase inteira em um lugar mais silencioso." : "Too little speech. Read the whole sentence somewhere quieter."
                case SpeakerProfile.Problem.mixed:
                    problem = pt ? "Essa leitura não combinou com a anterior. Repita sem outras vozes por perto." : "That sample didn't match. Try again without other voices nearby."
                case SpeakerProfile.Problem.storage, SpeakerProfile.Problem.missingProfile:
                    problem = pt ? "Não consegui acessar o perfil nas Chaves do Mac." : "Could not access the profile in Keychain."
                default:
                    problem = pt ? "Verifique o microfone e a conexão para baixar o modelo de voz." : "Check your microphone and connection for the voice model download."
                }
            }
        }
    }
}
