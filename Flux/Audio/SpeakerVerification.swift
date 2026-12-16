import Foundation
import CryptoKit
import MLX
import MLXAudioCodecs

/// Three independent readings. Raw microphone data never becomes part of a profile.
struct SpeakerProfile: Codable, Equatable, Sendable {
    static let dimension = 192
    let vectors: [[Float]]
    let version: Int

    enum Problem: Error, Equatable {
        case tooShort, unusable, mixed, missingProfile, weights, storage
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == dimension, b.count == dimension else { return -1 }
        let dot = zip(a, b).reduce(Float.zero) { $0 + $1.0 * $1.1 }
        return dot.isFinite ? dot : -1
    }

    static func valid(_ vector: [Float]) -> Bool {
        abs(similarity(vector, vector) - 1) < 0.02
    }

    static func validate(_ candidate: [Float], against previous: [[Float]]) throws {
        guard valid(candidate) else { throw Problem.unusable }
        guard previous.allSatisfy({ valid($0) && similarity($0, candidate) >= 0.36 }) else { throw Problem.mixed }
    }

    init(_ vectors: [[Float]]) throws {
        guard vectors.count == 3 else { throw Problem.missingProfile }
        for i in vectors.indices { try Self.validate(vectors[i], against: Array(vectors.prefix(i))) }
        self.vectors = vectors
        self.version = 1
    }

    var isValid: Bool { version == 1 && (try? Self(vectors)) != nil }

    /// Median agreement prevents one atypical enrollment reading from deciding the result.
    func score(_ sample: [Float]) -> Float {
        guard isValid, Self.valid(sample) else { return -1 }
        return vectors.map { Self.similarity($0, sample) }.sorted()[1]
    }

    func accepts(_ samples: [[Float]], strict: Bool) -> Bool {
        guard !samples.isEmpty else { return false }
        return samples.allSatisfy { score($0) >= (strict ? 0.48 : 0.36) }
    }
}

enum SpeakerWeights {
    static let revision = "e749e6e08557f4a3ceb6ce3bf6f0b79efe592a77"
    static let checksum = "76ea14d750a69f900c1545d586f8069f1805c38e7226a2eebf4c90b4dd5804c3"
    static var file: URL {
        URL.cachesDirectory.appending(path: "io.github.paulomoguerra.flux/ECAPA-76ea14d7.safetensors")
    }

    static func verified(_ data: Data) -> Bool {
        data.count == 41_637_032 && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == checksum
    }

    /// Only downloads public model weights. No audio, profile or account data is sent.
    static func prepare() async throws -> URL {
        if let data = try? Data(contentsOf: file, options: .mappedIfSafe), verified(data) { return file }
        let url = URL(string: "https://huggingface.co/aufklarer/SpeechBrain-ECAPA-VoxCeleb-20M-MLX/resolve/\(revision)/model.safetensors")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: url)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, verified(data) else { throw SpeakerProfile.Problem.weights }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return file
    }
}

extension SpeechEngine {
    func prepareSpeaker() async throws {
        guard speakerEncoder == nil else { return }
        let url = try await SpeakerWeights.prepare()
        try Task.checkCancellation()
        if speakerEncoder == nil { speakerEncoder = try EcapaSpeakerEncoder.fromWeights(url) }
    }

    /// Match only the speech span. Remove silence without cutting the spaces between words.
    /// Separate windows of a long command must independently match the enrolled speaker.
    func speakerVectors(_ samples: [Float], enrolling: Bool = false) async throws -> [[Float]] {
        guard samples.count >= 6_400, samples.count <= 16_000 * 31 else { throw SpeakerProfile.Problem.tooShort }
        guard samples.allSatisfy(\.isFinite) else { throw SpeakerProfile.Problem.unusable }
        try await prepareSpeaker()
        guard let model = speakerEncoder else { throw SpeakerProfile.Problem.weights }
        let session = try await startVoiceDetection()
        let vad = try voiceChances(samples, session: session)
        let voiced = vad.indices.filter { vad[$0] > 0.5 }
        guard voiced.count >= (enrolling ? 42 : 11), let first = voiced.first, let last = voiced.last else {
            throw SpeakerProfile.Problem.tooShort
        }
        let start = max(0, first - 3) * Endpointer.chunk
        let end = min(samples.count, (last + 4) * Endpointer.chunk)
        let signal = Self.leveled(Array(samples[start..<end]))
        guard signal.count >= 6_400 else { throw SpeakerProfile.Problem.tooShort }
        func encode(_ clip: [Float]) throws -> [Float] {
            try Task.checkCancellation()
            let vector = try model.encode(MLXArray(clip)).asType(.float32).asArray(Float.self)
            guard SpeakerProfile.valid(vector) else { throw SpeakerProfile.Problem.unusable }
            return vector
        }
        if enrolling { return [try encode(signal)] }
        let width = 16_000 * 3
        if signal.count <= width { return [try encode(signal)] }
        let count = (signal.count + width - 1) / width
        return try (0..<count).map { i in
            let offset = (signal.count - width) * i / (count - 1)
            return try encode(Array(signal[offset..<(offset + width)]))
        }
    }
}
