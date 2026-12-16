import Foundation
import MLXAudioTTS

/// Turns text into the phonemes the voice model reads.
/// English goes to the library's own processor. Portuguese goes through eSpeak NG set to Brazilian
/// Portuguese, which is what the voice model was trained on. The library's built-in Portuguese
/// dictionary is European and garbles everyday words, so it is only the fallback when eSpeak is missing.
final class BrazilianTextProcessor: TextProcessor, @unchecked Sendable {
    private let english = MisakiTextProcessor()
    private let fallback = KokoroMultilingualProcessor()
    private var known: [String: String] = [:]
    private let lock = NSLock()

    static var espeakPath: String? { Paths.resolve("espeak-ng") }

    func prepare() async throws {
        try await english.prepare()
        if Self.espeakPath == nil { try? await fallback.prepare(for: "pt") }
    }

    func process(text: String, language: String?) throws -> String {
        let code = language?.lowercased() ?? "en-us"
        guard code.hasPrefix("pt") else {
            return try english.process(text: text, language: language)
        }
        guard let espeak = Self.espeakPath else {
            return try fallback.process(text: text, language: "pt")
        }

        // eSpeak drops punctuation, and the voice needs it for rhythm, so phonemize between the marks.
        var output = ""
        var chunk = ""
        func flush() {
            let words = chunk.trimmingCharacters(in: .whitespaces)
            chunk = ""
            guard !words.isEmpty else { return }
            let phonemes = phonemize(words, espeak: espeak)
            if !output.isEmpty, !output.hasSuffix(" ") { output += " " }
            output += phonemes
        }
        for character in text {
            if ",.!?:;".contains(character) {
                flush()
                output += String(character)
            } else {
                chunk.append(character)
            }
        }
        flush()
        return output.trimmingCharacters(in: .whitespaces)
    }

    /// The same clean-up the voice model's own training pipeline applies to eSpeak output.
    private static let merges: [(String, String)] = [
        ("a^ɪ", "I"), ("a^ʊ", "W"), ("d^z", "ʣ"), ("d^ʒ", "ʤ"), ("e^ɪ", "A"), ("o^ʊ", "O"),
        ("ə^ʊ", "Q"), ("s^s", "S"), ("t^s", "ʦ"), ("t^ʃ", "ʧ"), ("ɔ^ɪ", "Y"),
    ]

    private func phonemize(_ words: String, espeak: String) -> String {
        let key = words.lowercased()
        if let hit = lock.withLock({ known[key] }) { return hit }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: espeak)
        process.arguments = ["-v", "pt-br", "-q", "--ipa", "--tie=^", "--", words]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let watchdog = DispatchWorkItem { [weak process] in
            if process?.isRunning == true { process?.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: watchdog)
        defer { watchdog.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var phonemes = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        phonemes = phonemes.replacingOccurrences(of: #"\([a-z-]+\)"#, with: "", options: .regularExpression)
        for (from, to) in Self.merges { phonemes = phonemes.replacingOccurrences(of: from, with: to) }
        phonemes = phonemes.replacingOccurrences(of: "^", with: "").replacingOccurrences(of: "-", with: "")
        lock.withLock {
            if known.count > 2000 { known.removeAll() }
            known[key] = phonemes
        }
        return phonemes
    }
}
