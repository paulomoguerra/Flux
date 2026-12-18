import Foundation
import NaturalLanguage

/// Sentence vectors from Apple's NaturalLanguage framework, computed on this Mac. Nothing is sent anywhere. Where the system has no
/// model for the language, the answer is nil and `Recall` falls back to the words alone.
final class MeaningIndex: MeaningScoring {
    private let model: NLEmbedding?
    private var vectors: [String: [Double]] = [:]

    init() {
        model = NLEmbedding.sentenceEmbedding(for: .portuguese) ?? NLEmbedding.sentenceEmbedding(for: .english)
    }

    func similarity(_ a: String, _ b: String) -> Double? {
        guard let model, let x = vector(a, model), let y = vector(b, model), x.count == y.count, !x.isEmpty else { return nil }
        var dot = 0.0, sumX = 0.0, sumY = 0.0
        for (u, v) in zip(x, y) {
            dot += u * v
            sumX += u * u
            sumY += v * v
        }
        guard sumX > 0, sumY > 0 else { return 0 }
        return dot / (sumX.squareRoot() * sumY.squareRoot())
    }

    func discardVectors() {
        vectors.removeAll()
    }

    private func vector(_ text: String, _ model: NLEmbedding) -> [Double]? {
        if let cached = vectors[text] { return cached }
        guard let value = model.vector(for: text) else { return nil }
        if vectors.count > 400 { vectors.removeAll(keepingCapacity: true) }
        vectors[text] = value
        return value
    }
}
