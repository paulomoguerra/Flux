import Foundation

/// Finds something on a picture of a window, for controls that have no name to read: a star, a bin, a gear.
/// A small vision model in Ollama does it in about 0.2 s. It always answers with some place, right or not, so what it finds
/// is shown to the user and pressed only with their yes.
struct Eyes {
    static let model = "qwen3-vl:2b-instruct"
    let ollama: OllamaClient

    enum Problem: LocalizedError {
        case missing, blind
        var errorDescription: String? { self == .missing ? "missing" : "blind" }
    }

    /// The middle of `target`, as fractions of the picture's width and height.
    func find(_ target: String, in picture: Data) async throws -> CGPoint? {
        guard await ollama.installedModels().contains(Self.model) else { throw Problem.missing }
        let message = ChatMessage.user(
            "Point to the center of \"\(target)\" in this screenshot. Return only one [x,y] pair, normalized from 0 to 1000 with origin at the top left. No explanation.",
            images: [picture.base64EncodedString()])
        var answer = ""
        let stream = ollama.chat(model: Self.model, messages: [message], tools: [], think: .bool(false), keepAlive: .minutes(5), contextSize: 4096, maxTokens: 30)
        for try await event in stream { if case .content(let text) = event { answer += text } }
        return Self.point(in: answer)
    }

    static func point(in answer: String) -> CGPoint? {
        let numbers = answer.split { !$0.isNumber && $0 != "." }.compactMap { Double($0) }
        guard numbers.count == 2, numbers.allSatisfy({ (0...1000).contains($0) }) else { return nil }
        return CGPoint(x: numbers[0] / 1000, y: numbers[1] / 1000)
    }
}
